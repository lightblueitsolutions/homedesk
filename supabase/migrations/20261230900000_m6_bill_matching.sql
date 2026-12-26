-- M6, bill matching (Phase 2 section 11.4; finish plan M6; DL-6000 to DL-6006; card TC-P22M6-01).
-- A person with "Upload bills for matching" compares the billing software's list of bills with the
-- bills written on orders, inside one of their locations and a period. The two result tables exist since
-- Phase 2 and nothing has ever written to them; this gives them the missing columns, the one function
-- that fills them and the server-only door. It never changes an order, a bill or a payment.

-- ------------------------------------------------------------------ 1. comparing numbers
-- Spaces and letter case do not matter when two bill numbers are compared. Nothing else is tidied.
create function app.reconciliation_key(p_number text) returns text
language sql
immutable
parallel safe
set search_path = ''
as $$ select lower(regexp_replace(p_number, '[\s\u00A0\u2007\u202F\u200B\uFEFF]+', '', 'g')) $$;

-- The same number without leading zeros: only for the "is it this one?" hint, never to match.
create function app.reconciliation_loose_key(p_key text) returns text
language sql
immutable
parallel safe
set search_path = ''
as $$ select regexp_replace(p_key, '(^|[^0-9])0+(?=[0-9])', '\1', 'g') $$;

-- ------------------------------------------------------------------ 2. what a result holds
alter table public.reconciliation_uploads
  add column outside_count          integer not null default 0 check (outside_count >= 0),
  add column withdrawn_count        integer not null default 0 check (withdrawn_count >= 0),
  add column duplicate_count        integer not null default 0 check (duplicate_count >= 0),
  add column unreadable_count       integer not null default 0 check (unreadable_count >= 0),
  add column matched_total          numeric(16, 2) not null default 0,
  add column differs_billing_total  numeric(16, 2) not null default 0,
  add column differs_homedesk_total numeric(16, 2) not null default 0,
  add column billing_only_total     numeric(16, 2) not null default 0,
  add column homedesk_only_total    numeric(16, 2) not null default 0,
  add column duplicate_total        numeric(16, 2) not null default 0;
comment on column public.reconciliation_uploads.outside_count is 'Lines of the file dated outside the period: left out, and said on the page.';
comment on column public.reconciliation_uploads.withdrawn_count is 'Bills corrected to nothing in HomeDesk that the file does not have either: left out, and said on the page.';

alter table public.reconciliation_rows
  alter column invoice_number drop not null,
  add column homedesk_number text check (homedesk_number ~ '^[^[:cntrl:]]{1,60}$'),
  add column file_lines      integer[],
  add column orders          jsonb not null default '[]' check (jsonb_typeof(orders) = 'array'),
  add column problem         text check (problem in ('number_missing', 'number_unreadable', 'amount_unreadable', 'date_unreadable')),
  add column hint            text check (hint in ('other_date', 'other_location', 'leading_zeros')),
  add column hint_value      text check (char_length(hint_value) between 1 and 60),
  drop constraint reconciliation_rows_result_check,
  drop constraint reconciliation_rows_check,
  drop constraint reconciliation_rows_check1,
  add constraint reconciliation_rows_result_check
    check (result in ('matched', 'amount_differs', 'billing_only', 'homedesk_only', 'duplicate', 'unreadable')),
  add constraint reconciliation_rows_billing_check
    check (result = 'homedesk_only' or (file_row_number is not null and (billing_amount is not null or problem is not null or result = 'duplicate'))),
  add constraint reconciliation_rows_homedesk_check
    check (result in ('billing_only', 'duplicate', 'unreadable') or homedesk_amount is not null),
  add constraint reconciliation_rows_unreadable_check
    check (case result when 'unreadable' then problem is not null when 'duplicate' then true else problem is null end),
  add constraint reconciliation_rows_number_check check (invoice_number is not null or problem = 'number_missing');
comment on column public.reconciliation_rows.invoice_number is 'The number as the file has it; as HomeDesk has it when the file does not.';
comment on column public.reconciliation_rows.orders is 'The orders behind the number in HomeDesk on that day: id, number, amount, cancelled.';
comment on column public.reconciliation_rows.job_id is 'Not used: a number can stand on several orders, so orders holds them. A link here would also be checked once for every line.';
comment on column public.reconciliation_rows.hint is 'Where HomeDesk has something close: never counted as a match.';

-- A result belongs to the location, not to its maker: who loses the right, or the location, no longer
-- sees it. (The first rule also let the maker keep seeing it.)
alter policy reconciliation_uploads_select on public.reconciliation_uploads using (
  (tenant_id = (select app.current_tenant_id())
   and (branch_id = any ((select app.branch_ids_with('insights.reconciliation_upload'))::uuid[])
        or (branch_id is null
            and (select app.has_permission('insights.reconciliation_upload'))
            and (select app.has_permission('access.all_branches'))
            and not (select app.is_area_limited('insights')))))
  or (select app.is_super_admin()));
select app.p4_mirror_support_reads();

-- ------------------------------------------------------------------ 3. the comparison
-- The database does not know how many lines a file has, so it can take a slow way of joining: one that
-- walks all bills again for every line (46 s instead of 2 for the largest file). That way is closed
-- here: every table is read once, and the lists are then joined as whole lists.
create function app.reconciliation_compare(p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
set enable_nestloop = off
as $$
declare
  v_tenant    uuid := app.current_tenant_id();
  v_mine      uuid[] := app.branch_ids_with('insights.reconciliation_upload');
  v_branch    uuid;
  v_from      date;
  v_to        date;
  v_file      text := btrim(coalesce(p_args ->> 'file_name', ''));
  v_map       jsonb := p_args -> 'column_map';
  v_rows      jsonb := p_args -> 'rows';
  v_has_date  boolean;
  v_id        uuid := gen_random_uuid();
  v_me        uuid := app.current_staff_id();
begin
  if (p_args ->> 'branch_id') ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
    v_branch := (p_args ->> 'branch_id')::uuid;
  end if;
  if v_tenant is null or v_branch is null or not coalesce(v_branch = any (v_mine), false) then
    perform app.admin_fail('not_allowed', 'You may not match bills for this location.', '42501');
  end if;

  if not coalesce(pg_input_is_valid(p_args ->> 'from', 'date') and pg_input_is_valid(p_args ->> 'to', 'date')
                  and (p_args ->> 'from') ~ '^\d{4}-\d\d-\d\d$' and (p_args ->> 'to') ~ '^\d{4}-\d\d-\d\d$', false) then
    perform app.admin_fail('dates_invalid', 'Choose the first and the last day.', '22023');
  end if;
  v_from := (p_args ->> 'from')::date;
  v_to := (p_args ->> 'to')::date;
  if v_to < v_from then
    perform app.admin_fail('dates_invalid', 'The last day is before the first.', '22023');
  elsif v_to - v_from > 366 then
    perform app.admin_fail('period_too_long', 'Match at most one year at a time.', '22023');
  end if;

  if char_length(v_file) not between 1 and 200 or v_file ~ '[[:cntrl:]]'
     or jsonb_typeof(v_map) is distinct from 'object' or v_map - array['number', 'amount', 'date'] <> '{}'::jsonb
     or coalesce(btrim(v_map ->> 'number'), '') = '' or coalesce(btrim(v_map ->> 'amount'), '') = ''
     or exists (select 1 from jsonb_each(v_map) e where jsonb_typeof(e.value) not in ('string', 'null') or char_length(e.value #>> '{}') > 200)
     or jsonb_typeof(v_rows) is distinct from 'array' then
    perform app.admin_fail('value_invalid', 'Something in the file is not valid.', '22023');
  end if;
  v_has_date := coalesce(btrim(v_map ->> 'date'), '') <> '';
  if jsonb_array_length(v_rows) = 0 then
    perform app.admin_fail('file_empty', 'The file has no lines.', '22023');
  elsif jsonb_array_length(v_rows) > 20000 then
    perform app.admin_fail('too_many_rows', 'At most 20,000 lines at a time.', '22023');
  end if;
  if exists (select 1 from jsonb_array_elements(v_rows) e
             where jsonb_typeof(e) <> 'array' or coalesce(e ->> 0, '') !~ '^[1-9]\d{0,6}$') then
    perform app.admin_fail('value_invalid', 'Something in the file is not valid.', '22023');
  end if;

  -- One statement: read, compare, count and save, so the counts are the rows.
  with sent as (
    select (e ->> 0)::integer as line, btrim(e ->> 1) as number, btrim(e ->> 2) as amount, e ->> 3 as day
    from jsonb_array_elements(v_rows) e
  ), checked as (
    select s.line, nullif(s.number, '') as number,
           case when s.amount ~ '^-?\d{1,12}(\.\d{1,2})?$' then s.amount::numeric(14, 2) end as amount,
           case when s.day ~ '^\d{4}-\d\d-\d\d$' and pg_input_is_valid(s.day, 'date') then s.day::date end as day
    from sent s
  ), lines as materialized (
    select c.line, c.amount, c.day,
           case when char_length(c.number) > 60 or c.number ~ '[[:cntrl:]]'
                then left(regexp_replace(c.number, '[[:cntrl:]]+', ' ', 'g'), 60) else c.number end as number,
           case when c.number is null then 'number_missing'
                when char_length(c.number) > 60 or c.number ~ '[[:cntrl:]]' then 'number_unreadable'
                when c.amount is null then 'amount_unreadable'
                when v_has_date and c.day is null then 'date_unreadable' end as problem,
           v_has_date and c.day is not null and c.day not between v_from and v_to as is_outside
    from checked c
  ), billing as materialized (
    select app.reconciliation_key(l.number) as key, min(l.line) as line, array_agg(l.line order by l.line) as file_lines,
           (array_agg(l.number order by l.line))[1] as number, (array_agg(l.day order by l.line))[1] as day,
           -- Half a sum says nothing: none when one of the lines cannot be read.
           case when bool_and(l.amount is not null) then sum(l.amount) end as amount, min(l.problem) as problem
    from lines l
    where not l.is_outside and coalesce(l.problem, '') not in ('number_missing', 'number_unreadable')
    group by 1
  ), corrections as materialized (
    select c.corrects_row_id, sum(c.amount) as amount
    from public.invoice_rows c
    where c.tenant_id = v_tenant and c.corrects_row_id is not null
    group by 1
  ), bills as materialized (
    select app.reconciliation_key(r.invoice_number) as key, r.invoice_number as number, r.job_id, r.created_at, r.id,
           r.amount + coalesce(c.amount, 0) as amount
    from public.invoice_rows r
    left join corrections c on c.corrects_row_id = r.id
    where r.tenant_id = v_tenant and r.branch_id = v_branch and r.row_kind = 'invoice' and r.business_date between v_from and v_to
  ), per_order as (
    select b.key, b.job_id, sum(b.amount) as amount, (array_agg(b.number order by b.created_at, b.id))[1] as number
    from bills b group by b.key, b.job_id
  ), homedesk as materialized (
    select o.key, sum(o.amount) as amount,
           (array_agg(o.number order by j.created_at, j.id))[1] as number,
           jsonb_agg(jsonb_build_object('id', j.id, 'number', j.job_number, 'amount', o.amount, 'cancelled', j.cancelled_at is not null)
                     order by j.created_at, j.id) as orders
    from per_order o
    join public.jobs j on j.tenant_id = v_tenant and j.id = o.job_id
    group by o.key
  ), compared as materialized (
    select case when f.key is null then 'homedesk_only'
                when cardinality(f.file_lines) > 1 then 'duplicate'
                when f.problem is not null then 'unreadable'
                when h.key is null then 'billing_only'
                when f.amount = h.amount then 'matched'
                else 'amount_differs' end as result,
           coalesce(f.key, h.key) as key, coalesce(f.number, h.number) as number, h.number as homedesk_number, f.line,
           f.file_lines, f.amount as billing_amount, f.day, h.amount as homedesk_amount, coalesce(h.orders, '[]'::jsonb) as orders,
           f.problem
    from billing f
    full join homedesk h on h.key = f.key
    union all
    select 'unreadable', null, l.number, null, l.line, array[l.line], l.amount, l.day, null, '[]'::jsonb, l.problem
    from lines l
    where not l.is_outside and l.problem in ('number_missing', 'number_unreadable')
  ), kept as materialized (
    select * from compared c where not (c.result = 'homedesk_only' and c.homedesk_amount = 0)
  ), in_homedesk as materialized (
    select app.reconciliation_loose_key(k.key) as loose, min(k.homedesk_number) as number from kept k where k.homedesk_amount is not null group by 1
  ), elsewhere as materialized (
    -- In HomeDesk all the same: on another day here, or in another location this person may match for.
    select distinct on (x.key) x.key, x.branch_id, x.business_date
    from (select app.reconciliation_key(r.invoice_number) as key, r.id, r.branch_id, r.business_date
          from public.invoice_rows r
          where r.tenant_id = v_tenant and r.row_kind = 'invoice' and r.branch_id = any (v_mine)
            and not (r.branch_id = v_branch and r.business_date between v_from and v_to)) x
    where x.key in (select k.key from kept k where k.result = 'billing_only')
    order by x.key, (x.branch_id = v_branch) desc, x.business_date desc, x.id
  ), saved as (
    insert into public.reconciliation_uploads (id, tenant_id, branch_id, file_name, column_map, compared_from, compared_to, row_count,
      matched_count, amount_differs_count, billing_only_count, homedesk_only_count, duplicate_count, unreadable_count,
      outside_count, withdrawn_count, matched_total, differs_billing_total, differs_homedesk_total, billing_only_total,
      homedesk_only_total, duplicate_total, request_key, created_at, created_by)
    select v_id, v_tenant, v_branch, v_file, jsonb_strip_nulls(jsonb_build_object('number', btrim(v_map ->> 'number'), 'amount', btrim(v_map ->> 'amount'), 'date', nullif(btrim(v_map ->> 'date'), ''))), v_from, v_to, jsonb_array_length(v_rows),
           count(*) filter (where k.result = 'matched'), count(*) filter (where k.result = 'amount_differs'),
           count(*) filter (where k.result = 'billing_only'), count(*) filter (where k.result = 'homedesk_only'),
           count(*) filter (where k.result = 'duplicate'), count(*) filter (where k.result = 'unreadable'),
           (select count(*) from lines l where l.is_outside),
           (select count(*) from compared c where c.result = 'homedesk_only' and c.homedesk_amount = 0),
           coalesce(sum(k.homedesk_amount) filter (where k.result = 'matched'), 0),
           coalesce(sum(k.billing_amount) filter (where k.result = 'amount_differs'), 0),
           coalesce(sum(k.homedesk_amount) filter (where k.result = 'amount_differs'), 0),
           coalesce(sum(k.billing_amount) filter (where k.result = 'billing_only'), 0),
           coalesce(sum(k.homedesk_amount) filter (where k.result = 'homedesk_only'), 0),
           coalesce(sum(k.billing_amount) filter (where k.result = 'duplicate'), 0),
           gen_random_uuid(), clock_timestamp(), v_me
    from kept k
    returning id
  )
  insert into public.reconciliation_rows (tenant_id, upload_id, result, invoice_number, homedesk_number, file_row_number, file_lines,
    billing_amount, billing_on, homedesk_amount, orders, problem, hint, hint_value, created_by)
  select v_tenant, s.id, k.result, k.number, k.homedesk_number, k.line, k.file_lines, k.billing_amount, k.day, k.homedesk_amount,
         k.orders, k.problem,
         case when e.key is not null then case when e.branch_id = v_branch then 'other_date' else 'other_location' end
              when o.loose is not null then 'leading_zeros' end,
         case when e.key is not null then case when e.branch_id = v_branch then e.business_date::text end else o.number end,
         v_me
  from kept k
  cross join saved s
  left join elsewhere e on k.result = 'billing_only' and e.key = k.key
  left join in_homedesk o on k.result = 'billing_only' and o.loose = app.reconciliation_loose_key(k.key);

  return jsonb_build_object('id', v_id);
end;
$$;

-- The locations this person may match for, each with the columns chosen last time: the location's
-- own, else the company's latest. Column names only. A location that has closed can still be matched.
create function public.reconciliation_places() returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'is_active', b.is_active, 'own_format', b.uses_own_format, 'columns',
           (select u.column_map from public.reconciliation_uploads u where u.tenant_id = b.tenant_id
            order by (u.branch_id is not distinct from b.id) desc, u.created_at desc, u.id limit 1))
           order by b.is_active desc, b.name, b.id), '[]')
  from public.branches b
  where b.tenant_id = (select app.current_tenant_id())
    and b.id = any ((select app.branch_ids_with('insights.reconciliation_upload'))::uuid[])
$$;

-- Earlier results, newest first, with who made them and where: one page, or one result by its id. The
-- same people as the rule on the table; the lines themselves are read from their table under its rule.
create function public.reconciliation_history(p_id uuid default null, p_limit integer default 20, p_offset integer default 0)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select u.* from public.reconciliation_uploads u
    where u.tenant_id = (select app.current_tenant_id())
      and u.branch_id = any ((select app.branch_ids_with('insights.reconciliation_upload'))::uuid[])
      and (p_id is null or u.id = p_id)
  )
  select jsonb_build_object(
    'total', (select count(*) from mine),
    'items', coalesce((
      select jsonb_agg((to_jsonb(p) - array['tenant_id', 'request_key', 'created_by'])
                       || jsonb_build_object('branch_name', b.name, 'made_by', s.full_name) order by p.created_at desc, p.id)
      from (select * from mine order by created_at desc, id
            limit least(greatest(coalesce(p_limit, 20), 1), 100) offset greatest(coalesce(p_offset, 0), 0)) p
      join public.branches b on b.tenant_id = p.tenant_id and b.id = p.branch_id
      join public.staff_profiles s on s.tenant_id = p.tenant_id and s.id = p.created_by), '[]'))
$$;

-- ------------------------------------------------------------------ 4. the door
create function public.reconciliation_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null or coalesce(app.session_is_ai_connector(), false) then
    perform app.admin_fail('not_allowed', 'You may not do this.', '42501');
  end if;
  if p_action is distinct from 'compare' or jsonb_typeof(p_args) is distinct from 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  return app.reconciliation_compare(p_args);
end;
$$;

revoke all on function app.reconciliation_key(text), app.reconciliation_loose_key(text), app.reconciliation_compare(jsonb)
  from public, anon, authenticated, service_role;
revoke all on function public.reconciliation_places(), public.reconciliation_history(uuid, integer, integer), public.reconciliation_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.reconciliation_places(), public.reconciliation_history(uuid, integer, integer) to authenticated, service_role;
grant execute on function public.reconciliation_action(uuid, inet, text, jsonb) to service_role;

-- The one-time key of every save (standard step 10): this door joins the list that is live now, whatever
-- other changes have added to it.
do $$
declare
  v_old text := pg_get_functiondef('public.keyed_action(text,uuid,inet,text,jsonb,text)'::regprocedure);
  v_new text := replace(v_old, '''retention_action'',', '''retention_action'', ''reconciliation_action'',');
begin
  if length(v_new) - length(v_old) <> length(' ''reconciliation_action'',') then
    raise exception 'keyed_action: the list of doors was not found once';
  end if;
  execute v_new;
end;
$$;
