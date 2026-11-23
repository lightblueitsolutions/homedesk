-- P1 customers 4/4: actions on customers (Phase 1 sections 6.1 and 6.4).
-- Tier C (destructive operations: merge, change of mobile, anonymise; compliance data: import).
--
-- Two kinds of function:
--   security invoker (create_customer, customer_by_mobile, find_customers, import_customers): run as
--   the signed-in user, so row level security and every guard apply exactly as for a direct change;
--   security definer (change_customer_mobile, merge_customers, anonymise_customer and the merge
--   preview): reviewed actions that change protected fields. Each checks the tenant, the permission
--   and the customer's state itself, and writes its own activity log entry with the reason.

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------

-- Last four digits only, for logs (Playbook 10.4 item 5: never full phone numbers in logs).
create or replace function app.mask_phone(p_phone text) returns text
language sql immutable
set search_path = ''
as $$
  select case when p_phone is null then null else '******' || right(p_phone, 4) end
$$;

-- Tables whose rows can never change (the activity log, and later payments and other money rows):
-- they carry the core app.tg_refuse_change() trigger. Merge leaves their rows on the record they
-- were written for; screens and totals follow "Merged into" through app.customer_family_ids (DL-063).
create or replace function app.is_append_only(p_table regclass) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (select 1 from pg_catalog.pg_trigger t
                 where t.tgrelid = p_table and t.tgfoid = 'app.tg_refuse_change()'::regprocedure)
$$;

-- Every column in another table that points at a customer (composite key (tenant_id, x) ->
-- customers (tenant_id, id)). Merge moves all of them, so tables added later by other modules
-- (jobs, ...) are moved without changing this code. Append-only tables (money) are left out: their
-- rows keep the customer they were written for (DL-063).
create or replace function app.customer_reference_columns()
returns table (table_name text, column_name text)
language sql stable
set search_path = ''
as $$
  select rel.relname::text, att.attname::text
  from pg_catalog.pg_constraint con
  join pg_catalog.pg_class rel on rel.oid = con.conrelid
  join pg_catalog.pg_namespace n on n.oid = rel.relnamespace
  cross join lateral unnest(con.conkey, con.confkey) as k(col, ref_col)
  join pg_catalog.pg_attribute att on att.attrelid = con.conrelid and att.attnum = k.col
  join pg_catalog.pg_attribute ref on ref.attrelid = con.confrelid and ref.attnum = k.ref_col
  where con.contype = 'f'
    and con.confrelid = 'public.customers'::regclass
    and con.conrelid <> 'public.customers'::regclass
    and n.nspname = 'public'
    and ref.attname = 'id'
    and not app.is_append_only(con.conrelid)
  order by 1, 2
$$;

-- Append-only tables that point at customers: their rows stay put on merge.
create or replace function app.customer_append_only_columns()
returns table (table_name text, column_name text)
language sql stable
set search_path = ''
as $$
  select rel.relname::text, att.attname::text
  from pg_catalog.pg_constraint con
  join pg_catalog.pg_class rel on rel.oid = con.conrelid
  join pg_catalog.pg_namespace n on n.oid = rel.relnamespace
  cross join lateral unnest(con.conkey, con.confkey) as k(col, ref_col)
  join pg_catalog.pg_attribute att on att.attrelid = con.conrelid and att.attnum = k.col
  join pg_catalog.pg_attribute ref on ref.attrelid = con.confrelid and ref.attnum = k.ref_col
  where con.contype = 'f'
    and con.confrelid = 'public.customers'::regclass
    and con.conrelid <> 'public.customers'::regclass
    and n.nspname = 'public'
    and ref.attname = 'id'
    and app.is_append_only(con.conrelid)
  order by 1, 2
$$;

-- A customer and every record merged into it. Money screens and totals use this, because money
-- rows are never moved by a merge (DL-063).
create or replace function app.customer_family_ids(p_tenant_id uuid, p_customer_id uuid) returns uuid[]
language sql stable
set search_path = ''
as $$
  select array_agg(c.id order by c.id = p_customer_id desc, c.id)
  from public.customers c
  where c.tenant_id = p_tenant_id
    and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id)
$$;

comment on function app.customer_family_ids(uuid, uuid) is
  'The customer and every record merged into it (merge flattens chains, so one level is enough).';

-- How many records of each kind point at a customer.
create or replace function app.customer_reference_counts(p_tenant_id uuid, p_customer_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_ref    record;
  v_count  bigint;
  v_result jsonb := '{}';
begin
  for v_ref in select * from app.customer_reference_columns() loop
    execute format('select count(*) from public.%I where tenant_id = $1 and %I = $2', v_ref.table_name, v_ref.column_name)
      into v_count using p_tenant_id, p_customer_id;
    v_result := v_result || jsonb_build_object(v_ref.table_name,
      coalesce((v_result ->> v_ref.table_name)::bigint, 0) + v_count);
  end loop;
  return v_result;
end;
$$;

-- How many append-only records (money) point at a customer: they stay where they are on merge.
create or replace function app.customer_append_only_counts(p_tenant_id uuid, p_customer_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_ref    record;
  v_count  bigint;
  v_result jsonb := '{}';
begin
  for v_ref in select * from app.customer_append_only_columns() loop
    execute format('select count(*) from public.%I where tenant_id = $1 and %I = $2', v_ref.table_name, v_ref.column_name)
      into v_count using p_tenant_id, p_customer_id;
    if v_count > 0 then
      v_result := v_result || jsonb_build_object(v_ref.table_name,
        coalesce((v_result ->> v_ref.table_name)::bigint, 0) + v_count);
    end if;
  end loop;
  return v_result;
end;
$$;

-- The customer a record finally lives on, following "Merged into" links.
create or replace function app.resolve_merged_customer(p_tenant_id uuid, p_customer_id uuid) returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_id   uuid := p_customer_id;
  v_next uuid;
  i      int;
begin
  for i in 1..20 loop
    select c.merged_into_customer_id into v_next
    from public.customers c where c.tenant_id = p_tenant_id and c.id = v_id;
    exit when v_next is null;
    v_id := v_next;
  end loop;
  return v_id;
end;
$$;

-- Checks shared by the reviewed actions: signed in, permission, customer of the user's tenant.
create or replace function app.require_customer_action(p_permission text, p_customer_id uuid, p_reason text)
returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  if not app.has_permission(p_permission) then
    raise exception 'You do not have permission for this action.' using errcode = '42501';
  end if;
  if not app.can_view_customer(p_customer_id)
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    raise exception 'Customer not found.' using errcode = 'P0002';
  end if;
  if p_reason is not null and char_length(btrim(p_reason)) < 3 then
    raise exception 'Give a reason (at least 3 characters).' using errcode = '23514';
  end if;
  return v_tenant;
end;
$$;

-- ---------------------------------------------------------------------------
-- Create (one per mobile: an existing mobile opens the existing customer)
-- ---------------------------------------------------------------------------

create or replace function public.create_customer(
  p_mobile              text,
  p_name                text,
  p_source              text default 'phone',
  p_preferred_branch_id uuid default null,
  p_alternate_phone     text default null,
  p_gender              text default 'not_given',
  p_date_of_birth       date default null,
  p_address             jsonb default null
) returns table (customer_id uuid, is_existing boolean)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_mobile text;
  v_id     uuid;
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  v_mobile := app.normalise_phone(p_mobile, app.tenant_phone_country_code(v_tenant));
  if v_mobile is not null then
    select c.id into v_id from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
    if v_id is not null then
      customer_id := app.resolve_merged_customer(v_tenant, v_id);
      is_existing := true;
      return next;
      return;
    end if;
  end if;

  insert into public.customers (tenant_id, mobile, name, source, preferred_branch_id, alternate_phone, gender, date_of_birth)
  values (v_tenant, v_mobile, p_name, coalesce(p_source, 'phone'), p_preferred_branch_id, p_alternate_phone,
          coalesce(p_gender, 'not_given'), p_date_of_birth)
  returning id into v_id;

  if p_address is not null and nullif(btrim(p_address ->> 'address_text'), '') is not null then
    insert into public.customer_addresses
      (tenant_id, customer_id, label, label_text, address_text, map_link, landmark, pin_code, is_default)
    values
      (v_tenant, v_id, coalesce(p_address ->> 'label', 'home'), nullif(btrim(p_address ->> 'label_text'), ''),
       btrim(p_address ->> 'address_text'), nullif(btrim(p_address ->> 'map_link'), ''),
       nullif(btrim(p_address ->> 'landmark'), ''), nullif(btrim(p_address ->> 'pin_code'), ''), true);
  end if;

  customer_id := v_id;
  is_existing := false;
  return next;
end;
$$;

comment on function public.create_customer(text, text, text, uuid, text, text, date, jsonb) is
  'Adds a customer (and first address), or returns the existing customer with that mobile. Runs as the user.';

-- ---------------------------------------------------------------------------
-- Lookup by mobile (first-entry form): the customer card with flags and default address.
-- ---------------------------------------------------------------------------

create or replace function public.customer_by_mobile(p_mobile text) returns jsonb
language plpgsql stable
security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_mobile text;
  v_found  uuid;
  v_id     uuid;
  v_card   jsonb;
begin
  if v_tenant is null then
    return null;
  end if;
  v_mobile := app.normalise_phone(p_mobile, app.tenant_phone_country_code(v_tenant));
  if v_mobile is null then
    return null;
  end if;
  select c.id into v_found from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
  if v_found is null then
    return null;
  end if;
  v_id := app.resolve_merged_customer(v_tenant, v_found);

  select jsonb_build_object(
    'id', c.id, 'name', c.name, 'mobile', c.mobile, 'alternate_phone', c.alternate_phone,
    'status', c.status, 'last_job_at', c.last_job_at, 'preferred_branch_id', c.preferred_branch_id,
    'found_through_merged_id', case when v_found <> v_id then v_found end,
    'flags', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'flag_type_id', f.flag_type_id, 'name', ft.name, 'tone', ft.tone)
                       order by ft.sort_order, ft.name)
      from public.customer_flags f join public.flag_types ft on ft.tenant_id = f.tenant_id and ft.id = f.flag_type_id
      where f.tenant_id = c.tenant_id and f.customer_id = c.id and f.removed_at is null), '[]'::jsonb),
    'addresses', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'label', a.label, 'label_text', a.label_text,
                                          'address_text', a.address_text, 'landmark', a.landmark,
                                          'pin_code', a.pin_code, 'map_link', a.map_link,
                                          'latitude', a.latitude, 'longitude', a.longitude,
                                          'is_default', a.is_default)
                       order by a.is_default desc, a.created_at)
      from public.customer_addresses a
      where a.tenant_id = c.tenant_id and a.customer_id = c.id and a.deleted_at is null and a.erased_at is null), '[]'::jsonb))
  into v_card
  from public.customers c
  where c.tenant_id = v_tenant and c.id = v_id;
  return v_card;
end;
$$;

comment on function public.customer_by_mobile(text) is
  'The customer card for a mobile (following merges): flags and addresses. Null when not found or not visible.';

-- ---------------------------------------------------------------------------
-- Directory and global search: by mobile (or alternate phone) prefix, name, or pin code; filters by
-- preferred branch, flag and last job date. Runs as the user, so it shows only what they may see.
-- ---------------------------------------------------------------------------

create or replace function public.find_customers(
  p_query        text default null,
  p_branch_id    uuid default null,
  p_flag_type_id uuid default null,
  p_last_job     text default 'any',
  p_sort         text default 'recent',
  p_limit        integer default 50,
  p_offset       integer default 0
) returns table (
  id                      uuid,
  name                    text,
  mobile                  text,
  alternate_phone         text,
  status                  text,
  merged_into_customer_id uuid,
  preferred_branch_id     uuid,
  last_job_at             timestamptz,
  created_at              timestamptz,
  default_address         text,
  default_pin_code        text,
  flags                   jsonb,
  total_count             bigint
)
language plpgsql stable
security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_q      text := nullif(btrim(coalesce(p_query, '')), '');
  v_digits text;
  v_like   text;
  v_is_phone boolean;
begin
  if v_tenant is null then
    return;
  end if;
  if p_last_job not in ('any', '7d', '30d', '90d', 'over_90d', 'never') then
    raise exception 'Unknown last job filter.' using errcode = '22023';
  end if;
  if p_sort not in ('recent', 'name', 'last_job') then
    raise exception 'Unknown sort.' using errcode = '22023';
  end if;
  v_is_phone := v_q is not null and v_q ~ '^[+0-9 ()-]+$';
  if v_is_phone then
    v_digits := app.normalise_phone(v_q, app.tenant_phone_country_code(v_tenant));
    if char_length(coalesce(v_digits, '')) < 3 then
      return;
    end if;
  elsif v_q is not null then
    if char_length(v_q) < 2 then
      return;
    end if;
    v_like := '%' || replace(replace(replace(lower(v_q), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return query
  with matched as (
    select c.*
    from public.customers c
    where c.tenant_id = v_tenant
      and c.status <> 'anonymised'
      and (v_q is null
           or (v_is_phone and (c.mobile like v_digits || '%' or c.alternate_phone like v_digits || '%'
                               or (char_length(v_digits) = 6 and exists (
                                     select 1 from public.customer_addresses a
                                     where a.tenant_id = c.tenant_id and a.customer_id = c.id
                                       and a.pin_code = v_digits and a.deleted_at is null and a.erased_at is null))))
           or (not v_is_phone and lower(c.name) like v_like))
      and (p_branch_id is null or c.preferred_branch_id = p_branch_id)
      and (p_flag_type_id is null or exists (
             select 1 from public.customer_flags f
             where f.tenant_id = c.tenant_id and f.customer_id = c.id
               and f.flag_type_id = p_flag_type_id and f.removed_at is null))
      and case p_last_job
            when 'any' then true
            when '7d' then c.last_job_at >= now() - interval '7 days'
            when '30d' then c.last_job_at >= now() - interval '30 days'
            when '90d' then c.last_job_at >= now() - interval '90 days'
            when 'over_90d' then c.last_job_at < now() - interval '90 days'
            when 'never' then c.last_job_at is null
          end
  )
  select m.id, m.name, m.mobile, m.alternate_phone, m.status, m.merged_into_customer_id, m.preferred_branch_id,
         m.last_job_at, m.created_at,
         da.address_text, da.pin_code,
         coalesce((select jsonb_agg(jsonb_build_object('flag_type_id', f.flag_type_id, 'name', ft.name, 'tone', ft.tone)
                                    order by ft.sort_order, ft.name)
                   from public.customer_flags f
                   join public.flag_types ft on ft.tenant_id = f.tenant_id and ft.id = f.flag_type_id
                   where f.tenant_id = m.tenant_id and f.customer_id = m.id and f.removed_at is null), '[]'::jsonb),
         count(*) over ()
  from matched m
  left join lateral (
    select a.address_text, a.pin_code from public.customer_addresses a
    where a.tenant_id = m.tenant_id and a.customer_id = m.id and a.is_default
    limit 1
  ) da on true
  order by
    (m.status = 'active') desc,
    case when v_is_phone and m.mobile = v_digits then 0 else 1 end,
    case when p_sort = 'name' then lower(m.name) end,
    case when p_sort = 'last_job' then m.last_job_at end desc nulls last,
    case when p_sort = 'recent' then m.created_at end desc,
    m.id
  limit least(greatest(coalesce(p_limit, 50), 1), 200)
  offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

comment on function public.find_customers(text, uuid, uuid, text, text, integer, integer) is
  'Customer directory and global search. Runs as the signed-in user (row level security applies).';

-- ---------------------------------------------------------------------------
-- Change mobile (Branch Manager / Owner, reason required, logged). If the new number belongs to
-- another customer, the screen offers Merge instead: the error carries that customer's id.
-- ---------------------------------------------------------------------------

create or replace function public.change_customer_mobile(p_customer_id uuid, p_new_mobile text, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.change_mobile', p_customer_id, coalesce(p_reason, ''));
  v_old    public.customers;
  v_new    text;
  v_other  uuid;
begin
  select * into v_old from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id for update;
  if v_old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  v_new := app.normalise_phone(p_new_mobile, app.tenant_phone_country_code(v_tenant));
  if v_new is null or v_new !~ '^[0-9]{6,15}$' then
    raise exception 'Enter a valid mobile number.' using errcode = '23514';
  end if;
  if v_new = v_old.mobile then
    raise exception 'This is already the customer''s mobile.' using errcode = '23514';
  end if;
  select c.id into v_other from public.customers c where c.tenant_id = v_tenant and c.mobile = v_new;
  if v_other is not null then
    raise exception 'This mobile belongs to another customer.'
      using errcode = '23505', hint = app.resolve_merged_customer(v_tenant, v_other)::text;
  end if;

  update public.customers set mobile = v_new where tenant_id = v_tenant and id = p_customer_id;

  perform app.log_activity(v_tenant, 'customers.customer.mobile_changed', 'customers', p_customer_id, null,
    jsonb_build_object('mobile', app.mask_phone(v_old.mobile)),
    jsonb_build_object('mobile', app.mask_phone(v_new), 'reason', btrim(p_reason)));
end;
$$;

comment on function public.change_customer_mobile(uuid, text, text) is
  'Changes a customer''s mobile ("Change customer mobile" permission, reason, logged with masked numbers).';

-- ---------------------------------------------------------------------------
-- Merge (Owner, Branch Manager). The kept record gets every job, address, note, photo, flag and
-- payment; the other becomes "Merged into …" and read-only. Cannot be undone. Logged with both ids.
-- ---------------------------------------------------------------------------

create or replace function app.check_merge(p_keep_id uuid, p_merge_id uuid, p_reason text) returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid;
begin
  v_tenant := app.require_customer_action('customers.merge', p_keep_id, p_reason);
  perform app.require_customer_action('customers.merge', p_merge_id, p_reason);
  if p_keep_id = p_merge_id then
    raise exception 'Pick two different records.' using errcode = '23514';
  end if;
  if exists (select 1 from public.customers c
             where c.tenant_id = v_tenant and c.id in (p_keep_id, p_merge_id) and c.status <> 'active') then
    raise exception 'Only active records can be merged.' using errcode = '42501';
  end if;
  return v_tenant;
end;
$$;

create or replace function public.merge_customers_preview(p_keep_id uuid, p_merge_id uuid) returns jsonb
language plpgsql stable
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.check_merge(p_keep_id, p_merge_id, null);
begin
  return jsonb_build_object(
    'moves', app.customer_reference_counts(v_tenant, p_merge_id),
    'kept_has', app.customer_reference_counts(v_tenant, p_keep_id),
    'stays_linked', app.customer_append_only_counts(v_tenant, p_merge_id));
end;
$$;

comment on function public.merge_customers_preview(uuid, uuid) is 'What a merge would move: record counts per kind.';

create or replace function public.merge_customers(p_keep_id uuid, p_merge_id uuid, p_reason text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.check_merge(p_keep_id, p_merge_id, coalesce(p_reason, ''));
  v_staff  uuid := app.current_staff_id();
  v_ref    record;
  v_count  bigint;
  v_moved  jsonb := '{}';
begin
  -- Lock both records in a fixed order, so two merges at once cannot deadlock.
  perform 1 from public.customers c
  where c.tenant_id = v_tenant and c.id in (p_keep_id, p_merge_id)
  order by c.id for update;
  if exists (select 1 from public.customers c
             where c.tenant_id = v_tenant and c.id in (p_keep_id, p_merge_id) and c.status <> 'active') then
    raise exception 'Only active records can be merged.' using errcode = '42501';
  end if;

  -- A flag the kept record already has is closed on the other record (one active flag of a kind).
  update public.customer_flags f
  set removed_at = now(), removed_by = v_staff, remove_reason = 'Merged into another record'
  where f.tenant_id = v_tenant and f.customer_id = p_merge_id and f.removed_at is null
    and exists (select 1 from public.customer_flags k
                where k.tenant_id = v_tenant and k.customer_id = p_keep_id
                  and k.flag_type_id = f.flag_type_id and k.removed_at is null);
  -- The kept record's default address stays the default.
  update public.customer_addresses a set is_default = false
  where a.tenant_id = v_tenant and a.customer_id = p_merge_id and a.is_default;

  for v_ref in select * from app.customer_reference_columns() loop
    execute format('update public.%I set %I = $1 where tenant_id = $2 and %I = $3',
                   v_ref.table_name, v_ref.column_name, v_ref.column_name)
      using p_keep_id, v_tenant, p_merge_id;
    get diagnostics v_count = row_count;
    v_moved := v_moved || jsonb_build_object(v_ref.table_name,
      coalesce((v_moved ->> v_ref.table_name)::bigint, 0) + v_count);
  end loop;

  -- Records merged into the other record earlier now point straight at the kept record.
  update public.customers c set merged_into_customer_id = p_keep_id
  where c.tenant_id = v_tenant and c.merged_into_customer_id = p_merge_id;

  update public.customers k
  set last_job_at = greatest(k.last_job_at, (select m.last_job_at from public.customers m
                                             where m.tenant_id = v_tenant and m.id = p_merge_id))
  where k.tenant_id = v_tenant and k.id = p_keep_id;

  update public.customers c
  set status = 'merged', merged_into_customer_id = p_keep_id, merged_at = now(), merged_by = v_staff
  where c.tenant_id = v_tenant and c.id = p_merge_id;

  perform app.log_activity(v_tenant, 'customers.customer.merged', 'customers', p_merge_id, null,
    jsonb_build_object('customer_id', p_merge_id, 'status', 'active'),
    jsonb_build_object('customer_id', p_merge_id, 'merged_into_customer_id', p_keep_id,
                       'reason', btrim(p_reason), 'moved', v_moved));
  return v_moved;
end;
$$;

comment on function public.merge_customers(uuid, uuid, text) is
  'Merges a duplicate into the kept customer ("Merge customers", reason). Cannot be undone. Logged with both ids.';

-- ---------------------------------------------------------------------------
-- Anonymise (Owner). Name becomes "Removed <customer label>", phone numbers and date of birth are
-- cleared, addresses, notes and photos are erased. Jobs, money and incentive records stay.
-- Records merged into this customer earlier are cleared too. Cannot be undone. Logged.
-- Every stored file is queued in file_removals in the same change; the server deletes the files
-- and confirm_file_removal records each one only once storage no longer has it (DL-053).
-- ---------------------------------------------------------------------------

create or replace function public.anonymise_customer(p_customer_id uuid, p_reason text, p_confirm text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.require_customer_action('customers.anonymise', p_customer_id, coalesce(p_reason, ''));
  v_staff  uuid := app.current_staff_id();
  v_label  text;
  v_ids    uuid[];
  v_paths  text[];
  v_counts jsonb;
begin
  if p_confirm is distinct from 'REMOVE' then
    raise exception 'Type REMOVE to confirm.' using errcode = '23514';
  end if;
  perform 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id for update;
  if app.customer_status(v_tenant, p_customer_id) <> 'active' then
    raise exception 'Only an active customer can be removed. Remove the record it was merged into.' using errcode = '42501';
  end if;

  select ts.customer_label_singular into v_label from public.tenant_settings ts where ts.tenant_id = v_tenant;
  select array_agg(c.id) into v_ids from public.customers c
  where c.tenant_id = v_tenant and (c.id = p_customer_id or c.merged_into_customer_id = p_customer_id);

  update public.customer_addresses a
  set address_text = 'Removed', label_text = null, map_link = null, landmark = null, pin_code = null,
      latitude = null, longitude = null, location_source = null, is_default = false, erased_at = now()
  where a.tenant_id = v_tenant and a.customer_id = any (v_ids) and a.erased_at is null;

  update public.customer_notes n set body = '', erased_at = now()
  where n.tenant_id = v_tenant and n.customer_id = any (v_ids) and n.erased_at is null;

  -- Files: the record keeps no name (stored paths are a random id only), and each file is queued
  -- for removal from storage, including files already soft-deleted to the recycle bin.
  with erased as (
    update public.attachments f set file_name = null, erased_at = now()
    where f.tenant_id = v_tenant and f.customer_id = any (v_ids) and f.erased_at is null
    returning f.id, f.customer_id, f.storage_path
  ), queued as (
    insert into public.file_removals (tenant_id, attachment_id, customer_id, storage_path, created_by)
    select v_tenant, e.id, e.customer_id, e.storage_path, v_staff from erased e
    on conflict (bucket, storage_path) do nothing
    returning storage_path
  )
  select coalesce(array_agg(storage_path), '{}') into v_paths from queued;

  update public.customers c
  set name = 'Removed ' || coalesce(v_label, 'Customer'), mobile = null, alternate_phone = null,
      date_of_birth = null, gender = 'not_given'
  where c.tenant_id = v_tenant and c.id = any (v_ids) and c.id <> p_customer_id;

  update public.customers c
  set name = 'Removed ' || coalesce(v_label, 'Customer'), mobile = null, alternate_phone = null,
      date_of_birth = null, gender = 'not_given', status = 'anonymised', anonymised_at = now(), anonymised_by = v_staff
  where c.tenant_id = v_tenant and c.id = p_customer_id;

  v_counts := app.customer_reference_counts(v_tenant, p_customer_id);
  perform app.log_activity(v_tenant, 'customers.customer.anonymised', 'customers', p_customer_id, null,
    jsonb_build_object('status', 'active'),
    jsonb_build_object('status', 'anonymised', 'reason', btrim(p_reason),
                       'records_cleared', cardinality(v_ids), 'files_removed', cardinality(v_paths),
                       'records_kept', v_counts));
  return jsonb_build_object('customer_id', p_customer_id, 'storage_paths', to_jsonb(v_paths));
end;
$$;

comment on function public.anonymise_customer(uuid, text, text) is
  'Removes a customer''s personal details for good ("Anonymise customer", reason, typed REMOVE). Logged.';

-- ---------------------------------------------------------------------------
-- File removals. The server deletes each queued file from storage, then calls this. The row is
-- marked removed only when storage really no longer holds the file; otherwise the attempt and its
-- error are recorded (after 5 attempts the row shows as failed, and is still tried again).
-- Signed-in users with "Anonymise customer", or the server's scheduled job (server key).
-- ---------------------------------------------------------------------------

create or replace function public.open_file_removals(p_customer_id uuid default null, p_limit integer default 100)
returns table (id uuid, customer_id uuid, storage_path text, status text, attempts integer, last_error text,
               last_attempt_at timestamptz)
language plpgsql stable
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  -- The server's scheduled job (server key) or the database itself; never a signed-in user.
  v_server boolean := not app.invoker_is_untrusted();
begin
  if not v_server and (v_tenant is null or not app.has_permission('customers.anonymise')) then
    raise exception 'You cannot remove personal details.' using errcode = '42501';
  end if;
  return query
    select r.id, r.customer_id, r.storage_path, r.status, r.attempts, r.last_error, r.last_attempt_at
    from public.file_removals r
    where r.status <> 'removed'
      and (v_server or r.tenant_id = v_tenant)
      and (p_customer_id is null or r.customer_id = p_customer_id
           or r.customer_id in (select c.id from public.customers c
                                where c.tenant_id = r.tenant_id and c.merged_into_customer_id = p_customer_id))
    order by r.created_at, r.id
    limit least(greatest(coalesce(p_limit, 100), 1), 500);
end;
$$;

comment on function public.open_file_removals(uuid, integer) is
  'Files still waiting to be deleted from storage (own tenant; every tenant for the server job).';

-- An upload link handed out before a removal stays valid for a while, so a file can land after its
-- removal was confirmed (R2). Every such file is still on the list (an upload needs a file record,
-- and removal queues every record's path), so the sweep reopens those rows. The nightly job runs it.
create or replace function public.reopen_late_file_removals(p_customer_id uuid default null) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_server boolean := not app.invoker_is_untrusted();
  v_count  integer;
begin
  if not v_server and (v_tenant is null or not app.has_permission('customers.anonymise')) then
    raise exception 'You cannot remove personal details.' using errcode = '42501';
  end if;
  update public.file_removals r
  set status = 'pending', removed_at = null, last_attempt_at = now(),
      last_error = 'A file arrived after it was removed.'
  where r.status = 'removed'
    and r.removed_at > now() - interval '7 days'
    and (v_server or r.tenant_id = v_tenant)
    and (p_customer_id is null or r.customer_id = p_customer_id
         or r.customer_id in (select c.id from public.customers c
                              where c.tenant_id = r.tenant_id and c.merged_into_customer_id = p_customer_id))
    and exists (select 1 from storage.objects o where o.bucket_id = r.bucket and o.name = r.storage_path);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

comment on function public.reopen_late_file_removals(uuid) is
  'Puts back on the removal list any file that arrived after its removal was confirmed (own tenant; every tenant for the server job).';

create or replace function public.confirm_file_removal(p_id uuid, p_error text default null) returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  -- The server's scheduled job (server key) or the database itself; never a signed-in user.
  v_server boolean := not app.invoker_is_untrusted();
  v_row    public.file_removals;
  v_left   boolean;
begin
  if not v_server and (v_tenant is null or not app.has_permission('customers.anonymise')) then
    raise exception 'You cannot remove personal details.' using errcode = '42501';
  end if;
  select * into v_row from public.file_removals r
  where r.id = p_id and (v_server or r.tenant_id = v_tenant)
  for update;
  if v_row.id is null then
    raise exception 'Not found.' using errcode = 'P0002';
  end if;
  if v_row.status = 'removed' then
    return 'removed';
  end if;
  select exists (select 1 from storage.objects o where o.bucket_id = v_row.bucket and o.name = v_row.storage_path)
    into v_left;
  if v_left then
    update public.file_removals r
    set attempts = r.attempts + 1, last_attempt_at = now(),
        last_error = left(coalesce(nullif(btrim(p_error), ''), 'The file is still in storage.'), 300),
        status = case when r.attempts + 1 >= 5 then 'failed' else 'pending' end
    where r.id = v_row.id;
    return case when v_row.attempts + 1 >= 5 then 'failed' else 'pending' end;
  end if;
  update public.file_removals r
  set status = 'removed', removed_at = now(), attempts = r.attempts + 1, last_attempt_at = now(), last_error = null
  where r.id = v_row.id;
  return 'removed';
end;
$$;

comment on function public.confirm_file_removal(uuid, text) is
  'Records a removal attempt: removed only when storage no longer holds the file, else the error is kept.';

-- Writes the one summary log line of a finished import. The rows themselves are logged by the
-- table triggers. Callable by signed-in users with "Import customers" only.
create or replace function app.log_customer_import(p_new integer, p_updated integer, p_errors integer) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.has_permission('customers.import') then
    raise exception 'You do not have permission to import customers.' using errcode = '42501';
  end if;
  perform app.log_activity(v_tenant, 'customers.customer.imported', 'customers', null, null, null,
    jsonb_build_object('new', p_new, 'updated', p_updated, 'errors', p_errors));
end;
$$;

-- ---------------------------------------------------------------------------
-- CSV import (Owner, Branch Manager). Rows arrive already read from the file by the server:
-- [{"line": 2, "mobile": ..., "name": ..., "alternate_phone", "address", "pin_code", "map_link",
--   "notes", "flags": "VIP; Difficult address"}]. Existing mobiles are only filled where empty,
-- never overwritten. A bad row is skipped and reported; the others go in. Up to 5,000 rows.
-- With p_dry_run (the preview) nothing is saved. Runs as the user: every rule applies per row.
-- ---------------------------------------------------------------------------

create or replace function public.import_customers(p_rows jsonb, p_dry_run boolean default true) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_cc       text;
  v_row      jsonb;
  v_index    integer;
  v_line     integer;
  v_mobile   text;
  v_name     text;
  v_address  text;
  v_pin      text;
  v_flags    text[];
  v_flag     text;
  v_flag_ids uuid[];
  v_flag_id  uuid;
  v_seen     text[] := '{}';
  v_existing public.customers;
  v_id       uuid;
  v_new      integer := 0;
  v_updated  integer := 0;
  v_errors   jsonb := '[]';
begin
  if v_tenant is null then
    raise exception 'Sign in first.' using errcode = '42501';
  end if;
  if not app.has_permission('customers.import') then
    raise exception 'You do not have permission to import customers.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'Rows must be a list.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'A file can have at most 5,000 rows.' using errcode = '22023';
  end if;
  v_cc := app.tenant_phone_country_code(v_tenant);

  begin
    for v_row, v_index in select r, i from jsonb_array_elements(p_rows) with ordinality as t(r, i) loop
      v_line := coalesce((v_row ->> 'line')::integer, v_index::integer + 1);
      begin
        v_mobile := app.normalise_phone(v_row ->> 'mobile', v_cc);
        v_name := nullif(btrim(v_row ->> 'name'), '');
        v_address := nullif(btrim(v_row ->> 'address'), '');
        v_pin := nullif(btrim(v_row ->> 'pin_code'), '');
        if v_mobile is null or not app.phone_is_valid(v_mobile, v_cc) then
          raise exception 'Mobile is missing or not valid. %', app.phone_rule_text(v_cc) using errcode = 'HD001';
        end if;
        if v_mobile = any (v_seen) then
          raise exception 'This mobile appears earlier in the file.' using errcode = 'HD001';
        end if;
        if v_name is null then
          raise exception 'Name is missing.' using errcode = 'HD001';
        end if;
        if v_address is not null and (v_pin is null or v_pin !~ '^[1-9][0-9]{5}$') then
          raise exception 'An address needs a 6-digit pin code.' using errcode = 'HD001';
        end if;
        if v_address is null and v_pin is not null then
          raise exception 'A pin code needs an address.' using errcode = 'HD001';
        end if;
        v_flag_ids := '{}';
        v_flags := array_remove(array(select nullif(btrim(x), '')
                                      from unnest(string_to_array(coalesce(v_row ->> 'flags', ''), ';')) x), null);
        foreach v_flag in array v_flags loop
          select ft.id into v_flag_id from public.flag_types ft
          where ft.tenant_id = v_tenant and ft.is_active and lower(ft.name) = lower(v_flag);
          if v_flag_id is null then
            raise exception 'Unknown flag "%". Add it in flag settings first.', v_flag using errcode = 'HD001';
          end if;
          v_flag_ids := v_flag_ids || v_flag_id;
        end loop;
        v_seen := v_seen || v_mobile;

        select * into v_existing from public.customers c where c.tenant_id = v_tenant and c.mobile = v_mobile;
        if v_existing.id is not null then
          v_id := app.resolve_merged_customer(v_tenant, v_existing.id);
          -- Fill only what is empty. Never overwrite.
          update public.customers c
          set alternate_phone = coalesce(c.alternate_phone, nullif(btrim(v_row ->> 'alternate_phone'), ''))
          where c.tenant_id = v_tenant and c.id = v_id and c.alternate_phone is null
            and nullif(btrim(v_row ->> 'alternate_phone'), '') is not null;
          if v_address is not null and not exists (
               select 1 from public.customer_addresses a
               where a.tenant_id = v_tenant and a.customer_id = v_id and a.deleted_at is null and a.erased_at is null) then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null and not exists (
               select 1 from public.customer_notes n
               where n.tenant_id = v_tenant and n.customer_id = v_id and n.deleted_at is null and n.erased_at is null) then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_updated := v_updated + 1;
        else
          insert into public.customers (tenant_id, mobile, name, alternate_phone, source)
          values (v_tenant, v_mobile, v_name, nullif(btrim(v_row ->> 'alternate_phone'), ''), 'import')
          returning id into v_id;
          if v_address is not null then
            insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
            values (v_tenant, v_id, v_address, v_pin, nullif(btrim(v_row ->> 'map_link'), ''));
          end if;
          if nullif(btrim(v_row ->> 'notes'), '') is not null then
            insert into public.customer_notes (tenant_id, customer_id, body) values (v_tenant, v_id, btrim(v_row ->> 'notes'));
          end if;
          v_new := v_new + 1;
        end if;
        foreach v_flag_id in array v_flag_ids loop
          insert into public.customer_flags (tenant_id, customer_id, flag_type_id)
          select v_tenant, v_id, v_flag_id
          where not exists (select 1 from public.customer_flags f
                            where f.tenant_id = v_tenant and f.customer_id = v_id
                              and f.flag_type_id = v_flag_id and f.removed_at is null);
        end loop;
      exception when others then
        v_errors := v_errors || jsonb_build_array(jsonb_build_object(
          'line', v_line,
          'message', case when sqlstate = 'HD001' then sqlerrm else 'Could not save this row: ' || sqlerrm end));
      end;
    end loop;
    if p_dry_run then
      -- Undo everything this preview did; the counts above are kept.
      raise exception 'preview' using errcode = 'HD000';
    end if;
  exception when sqlstate 'HD000' then
    null;
  end;

  if not p_dry_run then
    perform app.log_customer_import(v_new, v_updated, jsonb_array_length(v_errors));
  end if;
  return jsonb_build_object('new', v_new, 'updated', v_updated, 'errors', v_errors, 'dry_run', p_dry_run);
end;
$$;

comment on function public.import_customers(jsonb, boolean) is
  'CSV import: adds new customers, fills empty fields of existing ones, reports bad rows. Preview with p_dry_run.';

-- ---------------------------------------------------------------------------
-- Function rights. Postgres lets everyone run a new function; lock these down and grant back only
-- what signed-in users need (policies and guards call some helpers as the user).
-- ---------------------------------------------------------------------------

revoke execute on function
  app.normalise_phone(text, text),
  app.tenant_phone_country_code(uuid),
  app.customer_status(uuid, uuid),
  app.own_customer_ids(),
  app.can_view_customer(uuid),
  app.coords_from_map_link(text),
  app.check_customer_child(uuid, uuid, text, uuid, timestamptz),
  app.can_use_attachment_path(text),
  app.can_upload_attachment_path(text),
  app.phone_is_valid(text, text),
  app.phone_rule_text(text),
  app.is_map_link(text),
  app.mobile_in_use(uuid, text, uuid),
  app.invoker_is_untrusted(),
  app.is_append_only(regclass),
  app.customer_append_only_columns(),
  app.customer_append_only_counts(uuid, uuid),
  app.customer_family_ids(uuid, uuid),
  app.mask_phone(text),
  app.customer_reference_columns(),
  app.customer_reference_counts(uuid, uuid),
  app.resolve_merged_customer(uuid, uuid),
  app.require_customer_action(text, uuid, text),
  app.check_merge(uuid, uuid, text),
  app.log_customer_import(integer, integer, integer),
  app.tg_customers_normalise(),
  app.tg_customers_guard(),
  app.tg_customer_addresses_location(),
  app.tg_customer_addresses_guard(),
  app.tg_customer_addresses_default(),
  app.tg_customer_notes_guard(),
  app.tg_customer_flags_guard(),
  app.tg_attachments_guard(),
  app.tg_flag_types_normalise()
from public, anon, authenticated;

grant execute on function
  app.normalise_phone(text, text),
  app.tenant_phone_country_code(uuid),
  app.customer_status(uuid, uuid),
  app.own_customer_ids(),
  app.can_view_customer(uuid),
  app.coords_from_map_link(text),
  app.check_customer_child(uuid, uuid, text, uuid, timestamptz),
  app.can_use_attachment_path(text),
  app.can_upload_attachment_path(text),
  app.phone_is_valid(text, text),
  app.phone_rule_text(text),
  app.is_map_link(text),
  app.mobile_in_use(uuid, text, uuid),
  app.invoker_is_untrusted(),
  app.customer_family_ids(uuid, uuid),
  app.resolve_merged_customer(uuid, uuid),
  app.log_customer_import(integer, integer, integer)
to authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function
  public.create_customer(text, text, text, uuid, text, text, date, jsonb),
  public.customer_by_mobile(text),
  public.find_customers(text, uuid, uuid, text, text, integer, integer),
  public.change_customer_mobile(uuid, text, text),
  public.merge_customers_preview(uuid, uuid),
  public.merge_customers(uuid, uuid, text),
  public.anonymise_customer(uuid, text, text),
  public.import_customers(jsonb, boolean),
  public.open_file_removals(uuid, integer),
  public.reopen_late_file_removals(uuid),
  public.confirm_file_removal(uuid, text)
from public, anon;

grant execute on function
  public.create_customer(text, text, text, uuid, text, text, date, jsonb),
  public.customer_by_mobile(text),
  public.find_customers(text, uuid, uuid, text, text, integer, integer),
  public.change_customer_mobile(uuid, text, text),
  public.merge_customers_preview(uuid, uuid),
  public.merge_customers(uuid, uuid, text),
  public.anonymise_customer(uuid, text, text),
  public.import_customers(jsonb, boolean),
  public.open_file_removals(uuid, integer),
  public.reopen_late_file_removals(uuid),
  public.confirm_file_removal(uuid, text)
to authenticated, service_role;
