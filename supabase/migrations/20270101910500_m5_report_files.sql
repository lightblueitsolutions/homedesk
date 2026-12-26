-- M5, reports: downloads (docs/reports.md section 3, DL-5820 to DL-5829).
--
-- Asking for a file writes one export_jobs row. The file is made after the answer to the page has been
-- sent, or by the scheduled run when that did not finish. Every step here acts as the person who
-- asked, with the sign-in they asked from, so the file can hold only what they may see at that moment.
-- The rows are read once, in one statement, into app.report_file_rows; the server writes the file from
-- these pieces, puts it in a private store and reports how many rows it wrote. A different number
-- means no file.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('report-files', 'report-files', false, 209715200,
        array['application/pdf', 'text/csv', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
on conflict (id) do nothing;

-- The working record of a file. Not readable by anyone: it holds the sign-in the file is made with.
create table app.report_file_runs (
  -- It goes with the file's own record, when a company is removed.
  export_id   uuid primary key references public.export_jobs (id) on delete cascade,
  session_id  uuid not null,
  queued_at   timestamptz not null default now(),
  claimed_at  timestamptz,
  attempts    integer not null default 0,
  row_total   integer,
  -- What the person could see when the file was made, compared at every opening.
  rights      jsonb,
  -- The report the file was made from. An own report can be changed later; the file is still this one.
  base_key    text,
  -- A file with customers in it ends at once when a customer is removed from the company.
  has_customers boolean not null default true,
  removed_seen  integer not null default 0
);
create index customers_removed_idx on public.customers (tenant_id) where status = 'anonymised';
create index report_file_runs_queued_idx on app.report_file_runs (queued_at);

-- The rows between reading and writing. Emptied as soon as the file is done or has failed.
create unlogged table app.report_file_rows (
  export_id  uuid not null,
  section_no integer not null,
  chunk_no   integer not null,
  rows       jsonb not null,
  primary key (export_id, section_no, chunk_no)
);
revoke all on app.report_file_runs, app.report_file_rows from public, anon, authenticated, service_role;
-- Row rules on and no policy, as on every internal table: a right given by mistake later shows no row (DL-5255).
alter table app.report_file_runs enable row level security;
alter table app.report_file_rows enable row level security;

create function app.report_chunk_rows() returns integer language sql immutable set search_path = '' as $$ select 1000 $$;

-- The report an own report stands on, for the checks; any other key as it is.
create function app.report_file_base(p_key text, p_filters jsonb) returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case when p_key = 'own_report' then 'base_' || (app.own_report_find((p_filters ->> 'saved_report_id')::uuid)).base
              when exists (select 1 from app.reports r where r.report_key = p_key and not r.is_base) then p_key end
$$;

-- The locations of a report where this person has another part of HomeDesk too.
create function app.report_area_ids(p_key text, p_area text) returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select case -- Where this person reads customer names: everywhere with the full customer list, else through the order board.
              when p_area = 'customer_names' and app.permission_scope('customers.view') = 'full' then app.report_branch_ids(p_key)
              when p_area = 'customer_names'
              then array(select unnest(app.report_branch_ids(p_key)) intersect select unnest(app.branch_ids_with('jobs.view_queue')))
              -- The locations an own report over customers may name.
              when p_area = 'names_of_places' then app.visible_branch_ids_for('insights')
              when p_area = 'complaints'
              then array(select unnest(app.report_branch_ids(p_key)) intersect select unnest(app.branch_ids_with('jobs.manage_complaints')))
              -- Whose day-end closes this person may see: their typed reasons are in the Day-end summary.
              when p_area = 'closes'
              then array(select unnest(app.report_branch_ids(p_key)) intersect select unnest(app.money_close_branch_ids()))
              else array(select unnest(app.report_branch_ids(p_key)) except select unnest(app.area_off_branch_ids(p_area))) end
$$;

-- What the person may see now, as far as it can change a file's contents.
create function app.report_file_rights(p_key text) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'may', jsonb_build_object(
      'money', app.has_permission('insights.view_money_reports'),
      -- Everything about one customer is read from the full customer list.
      'customers', (select r.kind = 'sections' from app.reports r where r.report_key = p_key) and app.permission_scope('customers.view') = 'full',
      'ratings', app.can_view_ratings(),
      'wallets', app.can_read_wallets(),
      'compare', app.can_compare_branches(),
      'full_phones', not coalesce((select (to_jsonb(ts) ->> 'mask_phones')::boolean from public.tenant_settings ts
                                   where ts.tenant_id = app.current_tenant_id()), false)),
    'branch_ids', to_jsonb(app.report_branch_ids(p_key)),
    -- The locations of the other parts of HomeDesk the file's figures come from.
    'areas', (select coalesce(jsonb_object_agg(a.area, app.report_area_ids(p_key, a.area)), '{}'::jsonb)
              from app.reports r cross join lateral unnest(
                case when r.kind <> 'table' or exists (select 1 from app.report_columns c where c.report_key = p_key and (c.guard = 'customer' or c.value_type in ('customer', 'phone')))
                     then array['customer_names'] else '{}'::text[] end
                || case when p_key = 'day_end' then array['closes'] else '{}'::text[] end
                || case when p_key = 'base_customers' then array['names_of_places'] else '{}'::text[] end
                || case
                when r.kind = 'sections' then array['jobs', 'money', 'loyalty', 'messages', 'complaints']
                when p_key = 'redo_complaints' then array['complaints']
                when exists (select 1 from app.report_columns c where c.report_key = p_key
                             and (c.guard = 'money' or c.expr like '%area_off_branch_ids(''money'')%')) then array['money']
                else '{}'::text[] end) a(area) where r.report_key = p_key),
    'staff_ids', (select coalesce(jsonb_agg(d.id), '[]'::jsonb) from public.staff_directory() d))
$$;
-- True when everything in p_then is still allowed in p_now.
create function app.report_rights_hold(p_then jsonb, p_now jsonb) returns boolean
language sql
immutable
set search_path = ''
as $$
  select not exists (select 1 from jsonb_each_text(p_then -> 'may') t where t.value = 'true' and p_now -> 'may' ->> t.key is distinct from 'true')
     and p_now -> 'branch_ids' @> (p_then -> 'branch_ids')
     and not exists (select 1 from jsonb_each(p_then -> 'areas') t where not coalesce(p_now -> 'areas' -> t.key @> t.value, false))
     and p_now -> 'staff_ids' @> (p_then -> 'staff_ids')
$$;

-- Over after 24 hours, and at once when a customer was removed after a file with customers was made:
-- their name and number must not live on in it.
create function app.report_file_ended(p_e public.export_jobs, p_run app.report_file_runs) returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((p_e).status = 'ready' and ((p_e).expires_at <= now()
    or ((p_run).has_customers and (select count(*) from public.customers c where c.tenant_id = (p_e).tenant_id and c.status = 'anonymised') > (p_run).removed_seen)), false)
$$;

-- ---------------------------------------------------------------- asking
create function app.report_file_ask(p_session_id uuid, p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_key    text := p_args ->> 'key';
  v_format text := p_args ->> 'format';
  v_f      jsonb := coalesce(p_args -> 'filters', '{}'::jsonb);
  v_base   text;
  v_plan   jsonb;
  v_id     uuid;
begin
  if v_format is null or v_format not in ('pdf', 'xlsx', 'csv') or jsonb_typeof(v_f) <> 'object' then
    perform app.admin_fail('value_invalid', 'Unknown kind of file.', '22023');
  end if;
  begin
    v_base := app.report_file_base(v_key, v_f);
    if v_base is not null and app.report_may_download(v_base) then
      v_plan := case when v_key = 'own_report' then app.own_report_plan((v_f ->> 'saved_report_id')::uuid, v_f - 'saved_report_id')
                     else app.report_filters(v_key, v_f) end;
      if v_key = 'customer_360' and not exists (select 1 from public.customers c where c.tenant_id = v_tenant
                                                and c.id = (v_f ->> 'customer_id')::uuid and c.status = 'active') then
        v_plan := null;
      end if;
    end if;
  exception when invalid_text_representation then
    v_plan := null;
  end;
  if v_plan is null then
    perform app.admin_fail('not_allowed', 'You may not download this report.', '42501');
  end if;

  -- Five files at once are enough for one person. Asked one after the other, so the count holds.
  perform pg_advisory_xact_lock(hashtextextended('report_file:' || v_me::text, 0));
  if (select count(*) from public.export_jobs e join app.report_file_runs r on r.export_id = e.id
      where e.tenant_id = v_tenant and e.created_by = v_me and e.status in ('queued', 'preparing')) >= 5 then
    perform app.admin_fail('too_many', 'Five files are still being made. Wait for one to finish.', '53400');
  end if;

  -- The dates as they are now, so a file made after midnight holds the days that were asked for.
  insert into public.export_jobs (tenant_id, kind, report_key, file_format, filters, request_key, created_by)
  values (v_tenant, 'report', v_key, v_format,
          jsonb_strip_nulls(jsonb_build_object('from', v_plan -> 'from', 'to', v_plan -> 'to',
            'day', case when (select r.date_kind from app.reports r where r.report_key = v_base) = 'day' then v_plan -> 'from' end, 'branch_id', v_plan -> 'branch_id',
            'type_label', v_plan -> 'type_label', 'workspace_ids', v_plan -> 'workspace_ids', 'stage_ids', v_plan -> 'stage_ids',
            'mode_ids', v_plan -> 'mode_ids', 'staff_id', v_plan -> 'staff_id', 'customer_id', v_plan -> 'customer_id',
            'saved_report_id', v_f -> 'saved_report_id')),
          gen_random_uuid(), v_me)
  returning id into v_id;
  insert into app.report_file_runs (export_id, session_id) values (v_id, p_session_id);
  return jsonb_build_object('id', v_id, 'status', 'queued');
end;
$$;

-- ---------------------------------------------------------------- opening
create function app.report_file_open(p_id text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e   public.export_jobs;
  v_run app.report_file_runs;
  v_key text;
begin
  if p_id is null or p_id !~ '^[0-9a-f-]{36}$' then
    perform app.admin_fail('value_invalid', 'Not a file.', '22023');
  end if;
  select * into v_e from public.export_jobs e
  where e.id = p_id::uuid and e.tenant_id = app.current_tenant_id() and e.created_by = app.current_staff_id() and e.kind = 'report';
  select * into v_run from app.report_file_runs r where r.export_id = v_e.id;
  if v_e.id is null or v_run.export_id is null then
    perform app.admin_fail('not_found', 'This file is not yours.', 'P0002');
  end if;
  if v_e.status = 'expired' or app.report_file_ended(v_e, v_run) then
    perform app.admin_fail('link_ended', 'This link has ended. Make the file again.', '22023');
  elsif v_e.status <> 'ready' then
    perform app.admin_fail('not_ready', 'This file is not ready.', '22023');
  end if;
  -- The report it was made from; an own report must still be open to this person as well.
  v_key := v_run.base_key;
  if v_key is null or app.report_file_base(v_e.report_key, v_e.filters) is null
     or not app.report_may_download(v_key) or not app.report_rights_hold(v_run.rights, app.report_file_rights(v_key)) then
    perform app.admin_fail('not_allowed', 'What you may see has changed. Make the file again.', '42501');
  end if;
  update public.export_jobs set downloaded_at = now() where id = v_e.id and downloaded_at is null;
  perform app.log_activity(v_e.tenant_id, 'insights.report.exported', 'export_jobs', v_e.id, (v_e.filters ->> 'branch_id')::uuid, null,
    jsonb_build_object('report', v_e.report_key, 'format', v_e.file_format, 'rows', v_e.row_count) || v_e.filters);
  return jsonb_build_object('path', v_e.storage_path, 'report', v_e.report_key, 'format', v_e.file_format,
                            'from', v_e.filters -> 'from', 'to', v_e.filters -> 'to');
end;
$$;

create or replace function public.reports_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_tenant_id() is null or app.current_staff_id() is null or coalesce(app.session_is_ai_connector(), false) then
    perform app.admin_fail('not_allowed', 'You may not do this.', '42501');
  end if;
  case p_action
    when 'save_own' then return app.own_report_save(coalesce(p_args, '{}'::jsonb));
    when 'remove_own' then return app.own_report_remove(p_args ->> 'id');
    when 'download' then return app.report_file_ask(p_session_id, coalesce(p_args, '{}'::jsonb));
    when 'open_file' then return app.report_file_open(p_args ->> 'id');
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return null;
end;
$$;

-- ---------------------------------------------------------------- making (the server only)
create function app.report_file_close(p_id uuid, p_error text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from app.report_file_rows r where r.export_id = p_id;
  update public.export_jobs e set status = 'failed', error = left(p_error, 300) where e.id = p_id and e.status in ('queued', 'preparing');
  -- A file that is ready stays as it is, and the caller is told so: an answer can get lost after the
  -- file was finished.
  return jsonb_build_object('error', p_error, 'status', (select e.status from public.export_jobs e where e.id = p_id));
end;
$$;

-- Reads a report into the working copy, piece by piece. The rows, the count and the total row come from
-- one statement, so from one moment: an order entered meanwhile is in all three or in none.
create function app.report_file_read(p_id uuid, p_plan jsonb, out total bigint, out totals jsonb, out n bigint)
language plpgsql
security definer
set search_path = ''
as $$
declare
  a app.report_args := app.report_plan_args(p_plan);
begin
  execute format(
    'with t(n, v) as materialized (%s),
          r as materialized (select row_number() over () as _n, x.* from (%s) x),
          w as (insert into app.report_file_rows (export_id, section_no, chunk_no, rows)
                select $15, 0, ((q._n - 1) / $16)::integer, jsonb_agg(jsonb_build_array(%s) order by q._n) from r q group by 3)
     select t.n, t.v, (select count(*) from r) from t',
    p_plan ->> 'totals_sql', p_plan ->> 'rows_sql', p_plan ->> 'values_sql')
  into total, totals, n
  using a.tenant_id, a.branch_ids, a.from_day, a.to_day, a.from_at, a.to_at, a.workspace_ids, a.staff_id, a.stage_ids, a.mode_ids,
        a.names, a.mask_phones, a.time_zone, a.today, p_id, app.report_chunk_rows();
end;
$$;

-- Takes one file, reads its rows, and says what goes on top of it.
create function public.report_file_start(p_id uuid) returns jsonb
language plpgsql
security definer
set search_path = ''
set statement_timeout = '240s'
as $$
declare
  v_e       public.export_jobs;
  v_run     app.report_file_runs;
  v_key     text;
  v_plan    jsonb;
  v_out     jsonb;
  v_x       jsonb;
  v_count   bigint;
  v_totals  jsonb;
  v_n       bigint;
  v_rights  jsonb;
  v_names   jsonb;
  v_meta    jsonb;
  v_chunk   integer := app.report_chunk_rows();
begin
  select * into v_run from app.report_file_runs r where r.export_id = p_id for update skip locked;
  if v_run.export_id is null then
    return jsonb_build_object('error', 'busy');
  end if;
  select * into v_e from public.export_jobs e where e.id = p_id;
  if v_e.status not in ('queued', 'preparing') or v_run.claimed_at > now() - interval '6 minutes' then
    return jsonb_build_object('error', 'busy');
  end if;
  begin
    perform app.auth_act_as_session(v_run.session_id);
  exception when insufficient_privilege then
    return app.report_file_close(p_id, 'signed_out');
  end;
  if app.current_staff_id() is distinct from v_e.created_by or app.current_tenant_id() is distinct from v_e.tenant_id then
    return app.report_file_close(p_id, 'signed_out');
  end if;
  -- Counted before the rows are read: a customer removed while this file is made ends it too.
  update app.report_file_runs r set claimed_at = clock_timestamp(), attempts = r.attempts + 1,
    removed_seen = (select count(*) from public.customers c where c.tenant_id = v_e.tenant_id and c.status = 'anonymised')
  where r.export_id = p_id;
  update public.export_jobs e set status = 'preparing' where e.id = p_id and e.status = 'queued';
  delete from app.report_file_rows r where r.export_id = p_id;

  v_key := app.report_file_base(v_e.report_key, v_e.filters);
  if v_key is null or not app.report_may_download(v_key) then
    return app.report_file_close(p_id, 'not_allowed');
  end if;
  v_rights := app.report_file_rights(v_key);
  v_plan := case
    when v_e.report_key = 'own_report' then app.own_report_plan((v_e.filters ->> 'saved_report_id')::uuid, v_e.filters - 'saved_report_id')
    when (select r.kind from app.reports r where r.report_key = v_key) = 'table' then app.report_plan(v_key, v_e.filters)
    else app.report_filters(v_key, v_e.filters) end;
  if v_plan is null then
    return app.report_file_close(p_id, 'not_allowed');
  end if;

  begin
    if v_plan ? 'rows_sql' then
      select w.total, w.n, w.totals into v_count, v_n, v_totals from app.report_file_read(p_id, v_plan) w;
      if v_count is distinct from v_n then
        return app.report_file_close(p_id, 'rows_missing');
      end if;
      v_out := jsonb_build_object('sections', jsonb_build_array(jsonb_build_object('columns', v_plan -> 'columns', 'totals', v_totals, 'count', v_count,
        'chunks', ceil(v_count::numeric / v_chunk)::integer)));
    elsif v_key = 'customer_360' then
      v_x := app.report_customer_sections((v_plan ->> 'customer_id')::uuid);
      if v_x is null then
        return app.report_file_close(p_id, 'not_allowed');
      end if;
      insert into app.report_file_rows (export_id, section_no, chunk_no, rows)
      select p_id, (s.n - 1)::integer, ((r.n - 1) / v_chunk)::integer, jsonb_agg(r.v order by r.n)
      from jsonb_array_elements(v_x -> 'sections') with ordinality s(x, n)
      cross join lateral jsonb_array_elements(s.x -> 'rows') with ordinality r(v, n)
      group by 1, 2, 3;
      v_count := (v_x ->> 'count')::bigint;
      v_out := jsonb_build_object('customer', v_x -> 'customer_name', 'sections', (
        select jsonb_agg((s.x - 'rows') || jsonb_build_object('chunks', ceil((s.x ->> 'count')::numeric / v_chunk)::integer) order by s.n)
        from jsonb_array_elements(v_x -> 'sections') with ordinality s(x, n)));
    else
      v_x := public.report_run(v_key, v_e.filters);
      if v_x is null then
        return app.report_file_close(p_id, 'not_allowed');
      end if;
      v_out := jsonb_build_object('payload', v_x -> 'payload');
      v_count := null;
    end if;
  exception
    when query_canceled then return app.report_file_close(p_id, 'too_large');
    when others then
      raise warning 'report file %: % %', p_id, sqlstate, sqlerrm;
      return app.report_file_close(p_id, 'failed');
  end;
  update app.report_file_runs r set row_total = v_count, rights = v_rights, base_key = v_key,
    -- Typed words can hold a name as well, so a file with any text column counts as one with customers.
    has_customers = not (v_plan ? 'rows_sql') or exists (select 1 from jsonb_array_elements(v_plan -> 'columns') c where c ->> 'type' in ('customer', 'phone', 'text'))
  where r.export_id = p_id;

  v_names := app.report_names(v_e.tenant_id);
  select jsonb_build_object(
    'id', p_id, 'tenant_id', v_e.tenant_id, 'key', v_e.report_key, 'format', v_e.file_format, 'as_of', now(),
    'own_name', v_plan ->> 'name', 'base', v_plan ->> 'base',
    'company', coalesce(t.display_name, t.legal_name),
    'asked_by', v_names ->> v_e.created_by::text,
    'date_kind', (select r.date_kind from app.reports r where r.report_key = v_key),
    'settings', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(ts)) x(k, v)
                 where k in ('currency_code', 'time_zone', 'date_format', 'time_format', 'number_format', 'phone_country_code', 'country_code', 'state_code',
                             'branch_label_singular', 'branch_label_plural', 'branch_head_label', 'customer_label_singular', 'customer_label_plural')),
    'filters', jsonb_strip_nulls(jsonb_build_object(
      'from', v_plan -> 'from', 'to', v_plan -> 'to', 'type_label', v_plan -> 'type_label',
      'branches', case when (select r.is_company_wide from app.reports r where r.report_key = v_key) then null
        when v_out ? 'payload' and v_e.filters ->> 'branch_id' is null then null
        else (select jsonb_agg(b.name order by b.name, b.id) from public.branches b
              where b.tenant_id = v_e.tenant_id and b.id::text in (select jsonb_array_elements_text(v_plan -> 'branch_ids'))) end,
      'workspaces', app.report_filter_names(v_plan -> 'workspace_ids', v_names),
      'stages', app.report_filter_names(v_plan -> 'stage_ids', v_names),
      'modes', app.report_filter_names(v_plan -> 'mode_ids', v_names),
      'staff', v_names -> (v_plan ->> 'staff_id'))))
  into v_meta
  from public.tenants t left join public.tenant_settings ts on ts.tenant_id = t.id where t.id = v_e.tenant_id;
  return v_meta || v_out;
end;
$$;

create function app.report_filter_names(p_ids jsonb, p_names jsonb) returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_agg(p_names -> x order by p_names ->> x) from jsonb_array_elements_text(nullif(p_ids, 'null'::jsonb)) x where p_names ? x
$$;

create function public.report_file_chunk(p_id uuid, p_section integer, p_chunk integer) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select r.rows from app.report_file_rows r where r.export_id = p_id and r.section_no = p_section and r.chunk_no = p_chunk
$$;

create function public.report_file_done(p_id uuid, p_rows integer, p_path text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e   public.export_jobs;
  v_run app.report_file_runs;
begin
  select * into v_run from app.report_file_runs r where r.export_id = p_id for update;
  select * into v_e from public.export_jobs e where e.id = p_id;
  if v_e.status is distinct from 'preparing' then
    perform app.admin_fail('not_ready', 'This file is not being made.', '22023');
  end if;
  if p_path is distinct from v_e.tenant_id::text || '/' || p_id::text || '.' || v_e.file_format then
    perform app.admin_fail('value_invalid', 'Not the place of this file.', '22023');
  end if;
  if p_rows is null or p_rows is distinct from coalesce(v_run.row_total, p_rows) then
    perform app.admin_fail('rows_missing', 'The file does not hold every row.', '22023');
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'report-files' and o.name = p_path) then
    perform app.admin_fail('not_stored', 'The file is not in the store.', '22023');
  end if;
  -- Written in the asker's name, as everything about their file.
  begin
    perform app.auth_act_as_session(v_run.session_id);
  exception when insufficient_privilege then
    return app.report_file_close(p_id, 'signed_out');
  end;
  delete from app.report_file_rows r where r.export_id = p_id;
  update public.export_jobs e set status = 'ready', storage_path = p_path, row_count = p_rows, ready_at = now(), expires_at = now() + interval '24 hours'
  where e.id = p_id;
  -- The page waits for a short file. For a longer one the asker may have gone on with other work.
  if v_run.queued_at < now() - interval '20 seconds' then
    perform app.notify(v_e.tenant_id, v_e.created_by, 'insights.file_ready', jsonb_build_object('report', v_e.report_key, 'format', v_e.file_format, 'rows', p_rows),
                       'export_jobs', p_id, '/reports/files');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create function public.report_file_fail(p_id uuid, p_error text) returns jsonb
language sql
security definer
set search_path = ''
as $$
  select app.report_file_close(p_id, coalesce(nullif(regexp_replace(p_error, '[^a-z_]', '', 'g'), ''), 'failed'))
$$;

-- For the scheduled run: files to make, and files whose 24 hours are over.
create function public.report_files_due(p_limit integer default 3) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  for v_id in
    select r.export_id from app.report_file_runs r join public.export_jobs e on e.id = r.export_id
    where e.status in ('queued', 'preparing') and r.attempts >= 3 and r.claimed_at < now() - interval '6 minutes'
  loop
    perform app.report_file_close(v_id, 'failed');
  end loop;
  return jsonb_build_object(
    -- The oldest file of every company first, then each one's next: many files of one company do not
    -- hold up another.
    'make', coalesce((select jsonb_agg(x.export_id order by x.nr, x.queued_at) from (
      select r.export_id, r.queued_at, row_number() over (partition by e.tenant_id order by r.queued_at) as nr
      from app.report_file_runs r join public.export_jobs e on e.id = r.export_id
      where (e.status = 'queued' and r.queued_at < now() - interval '20 seconds') or (e.status = 'preparing' and r.claimed_at < now() - interval '6 minutes')
      order by nr, r.queued_at limit least(greatest(p_limit, 1), 20)) x), '[]'::jsonb),
    'remove', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'path', x.storage_path)) from (
      select e.id, e.storage_path from public.export_jobs e join app.report_file_runs r on r.export_id = e.id
      where e.status = 'ready' and app.report_file_ended(e, r) and e.storage_path like e.tenant_id::text || '/%'
      order by e.expires_at limit 100) x), '[]'::jsonb),
    -- Files in the store that no ready record stands for: the server stopped between storing and
    -- finishing. An hour is longer than any file takes.
    'sweep', coalesce((select jsonb_agg(x.name) from (
      select o.name from storage.objects o
      where o.bucket_id = 'report-files' and coalesce(o.updated_at, o.created_at) < now() - interval '1 hour'
        and not exists (select 1 from public.export_jobs e where e.storage_path = o.name and e.status = 'ready')
      order by o.created_at limit 100) x), '[]'::jsonb));
end;
$$;

create function public.report_file_removed(p_id uuid) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e public.export_jobs;
begin
  select e.* into v_e from public.export_jobs e join app.report_file_runs r on r.export_id = e.id where e.id = p_id and app.report_file_ended(e, r);
  if v_e.id is null then
    perform app.admin_fail('not_found', 'No such ended file.', 'P0002');
  end if;
  if exists (select 1 from storage.objects o where o.bucket_id = 'report-files' and o.name = v_e.storage_path) then
    perform app.admin_fail('still_stored', 'The file is still in the store.', '22023');
  end if;
  update public.export_jobs e set status = 'expired' where e.id = p_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- "My files" and the page that waits: the asker's own files of the last seven days.
create function public.report_files() returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'key', e.report_key, 'format', e.file_format, 'asked_at', e.created_at,
      'status', case when (select app.report_file_ended(x, r) from public.export_jobs x join app.report_file_runs r on r.export_id = x.id where x.id = e.id)
                     then 'expired' else e.status end,
      'error', e.error, 'rows', e.row_count, 'expires_at', e.expires_at, 'from', e.filters -> 'from', 'to', e.filters -> 'to',
      'name', (select s.name from public.saved_reports s where s.tenant_id = e.tenant_id and s.id::text = e.filters ->> 'saved_report_id'))
    order by e.created_at desc, e.id), '[]'::jsonb)
  from (select x.* from public.export_jobs x join app.report_file_runs r on r.export_id = x.id
        where x.tenant_id = app.current_tenant_id() and x.created_by = app.current_staff_id()
          and not coalesce(app.session_is_ai_connector(), false) and x.created_at > now() - interval '7 days'
        order by x.created_at desc limit 50) e
$$;

revoke all on function app.report_chunk_rows(), app.report_area_ids(text, text), app.report_file_ended(public.export_jobs, app.report_file_runs), app.report_file_base(text, jsonb), app.report_file_rights(text),
  app.report_rights_hold(jsonb, jsonb), app.report_file_ask(uuid, jsonb), app.report_file_open(text), app.report_file_close(uuid, text),
  app.report_filter_names(jsonb, jsonb), app.report_file_read(uuid, jsonb)
  from public, anon, authenticated, service_role;
revoke all on function public.report_file_start(uuid), public.report_file_chunk(uuid, integer, integer), public.report_file_done(uuid, integer, text),
  public.report_file_fail(uuid, text), public.report_files_due(integer), public.report_file_removed(uuid) from public, anon, authenticated;
grant execute on function public.report_file_start(uuid), public.report_file_chunk(uuid, integer, integer), public.report_file_done(uuid, integer, text),
  public.report_file_fail(uuid, text), public.report_files_due(integer), public.report_file_removed(uuid) to service_role;
revoke all on function public.report_files() from public, anon;
grant execute on function public.report_files() to authenticated;

-- The door for saves with a one-time key learns the new step. The newest text of the function is kept
-- as it is, whatever other changes added to it before this one.
do $$
declare
  v_def text := pg_get_functiondef('public.keyed_action(text, uuid, inet, text, jsonb, text)'::regprocedure);
begin
  if position('''reports_action''' in v_def) = 0 then
    if position('''referrals_action'',' in v_def) = 0 then
      raise exception 'keyed_action has a new shape: add reports_action by hand.';
    end if;
    execute replace(v_def, '''referrals_action'',', '''referrals_action'', ''reports_action'',');
  end if;
end;
$$;

-- The alert that a file is ready stands in the list of staff alerts (standard 6.1 section 11.3), so a company can
-- switch its push and email like any other. The list keeps everything else that was added to it.
do $$
declare
  v_def  text := pg_get_functiondef('app.notification_catalogue()'::regprocedure);
  v_next constant text := $x$    ('money.cash_overdue', $x$;
begin
  if length(v_def) - length(replace(v_def, v_next, '')) <> length(v_next) then
    raise exception 'reports: the list of staff alerts does not have the cash alert exactly once';
  end if;
  execute replace(v_def, v_next, $x$    ('insights.file_ready', false, array[]::text[]),
$x$ || v_next);
end;
$$;
