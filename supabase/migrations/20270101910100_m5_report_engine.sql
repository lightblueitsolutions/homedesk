-- M5, reports: the catalogue and the one reader (docs/reports.md sections 1 and 2, DL-5802 to DL-5806).
--
-- A report is one row in app.reports and its columns in app.report_columns. The page, the total row,
-- the download and the background file all go through app.report_plan, so the limits on locations,
-- money, customers, phone numbers and staff names are applied once, here, for all of them.
--
-- The SQL pieces in these two tables are written by migrations only: no role that signs in, and not
-- the server key either, can read or change them. What a person sends (dates, ids) never becomes SQL
-- text: it is passed as values $1 to $14.

create table app.reports (
  report_key      text primary key check (report_key ~ '^[a-z0-9_]{2,60}$'),
  sort_order      integer not null,
  group_key       text not null check (group_key in ('orders', 'money', 'customers', 'leads', 'staff', 'loyalty')),
  -- A second way to look at the same report ("by person"): shown on that report's page, not in the list.
  parent_key      text references app.reports (report_key),
  -- table: rows from "source"; sections: one customer; payload: an older reader with its own shape.
  kind            text not null default 'table' check (kind in ('table', 'sections', 'payload')),
  -- Any one of these opens the report.
  permission_keys text[] not null check (cardinality(permission_keys) between 1 and 4),
  -- A further condition, as SQL (true or false).
  gate            text,
  -- The part of HomeDesk that can be switched off for a person at a location.
  area            text,
  module_key      text,
  -- False for what belongs to another part of the plan (DL-5845).
  needs_insights  boolean not null default true,
  -- Locations the figures themselves are limited to, as SQL giving uuid[].
  branch_limit    text,
  source          text,
  date_kind       text not null default 'range' check (date_kind in ('range', 'day', 'now')),
  base_where      text,
  is_company_wide boolean not null default false,
  branch_expr     text,
  workspace_expr  text,
  staff_where     text,
  stage_expr      text,
  mode_expr       text,
  order_by        text,
  -- The base of people's own reports, never listed.
  is_base         boolean not null default false,
  check (kind = 'payload' or kind = 'sections' or source is not null)
);

create table app.report_columns (
  report_key text not null references app.reports (report_key),
  sort_order integer not null,
  column_key text not null check (column_key ~ '^[a-z0-9_]{1,40}$'),
  expr       text not null,
  value_type text not null check (value_type in (
    'text', 'int', 'heat', 'decimal', 'money', 'percent', 'date', 'datetime', 'month', 'duration', 'choice', 'choices',
    'order', 'branch', 'name', 'person', 'people', 'customer', 'phone')),
  -- For choice and choices: the list of words in the language file.
  choice_key text check ((choice_key is not null) = (value_type in ('choice', 'choices'))),
  -- The total row: 'sum', 'same' (the column's own formula over every row) or a formula.
  total      text,
  is_group   boolean not null default false,
  guard      text check (guard in ('money', 'customer')),
  primary key (report_key, column_key),
  unique (report_key, sort_order)
);
revoke all on app.reports, app.report_columns from public, anon, authenticated, service_role;
-- Row rules on and no policy, as on every internal table: a right given by mistake later shows no row (DL-5255).
alter table app.reports enable row level security;
alter table app.report_columns enable row level security;

-- A phone number as this company shows it. The switch arrives with the app shell change; until then
-- numbers are shown in full, as everywhere else.
create function app.report_phone(p_phone text, p_mask boolean) returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_phone is null or not p_mask then p_phone
              else '•••• ' || right(regexp_replace(p_phone, '[^0-9]', '', 'g'), 4) end
$$;

-- May this person open the report at all?
create function app.report_may_open(p_key text) returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def app.reports;
  v_ok  boolean;
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.report_key is null or app.current_tenant_id() is null or app.current_staff_id() is null
     or coalesce(app.session_is_ai_connector(), false) then
    return false;
  end if;
  if not exists (select 1 from unnest(v_def.permission_keys) k where app.has_permission(k)) then
    return false;
  end if;
  if (v_def.needs_insights and not app.module_on(app.current_tenant_id(), 'insights'))
     or (v_def.module_key is not null and not app.module_on(app.current_tenant_id(), v_def.module_key)) then
    return false;
  end if;
  if v_def.gate is not null then
    execute 'select ' || v_def.gate into v_ok;
    if not coalesce(v_ok, false) then
      return false;
    end if;
  end if;
  return cardinality(app.report_branch_ids(p_key)) > 0;
end;
$$;

-- Every location this person may see in this report.
create function app.report_branch_ids(p_key text) returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def   app.reports;
  v_ids   uuid[];
  v_limit uuid[];
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.report_key is null then
    return '{}'::uuid[];
  end if;
  v_ids := array(select distinct b from unnest(v_def.permission_keys) k cross join lateral unnest(app.branch_ids_with(k)) b);
  if v_def.branch_limit is not null then
    execute 'select ' || v_def.branch_limit into v_limit;
    v_ids := array(select unnest(v_ids) intersect select unnest(v_limit));
  end if;
  -- Locations where this part of HomeDesk is switched off for the person.
  if v_def.area is not null then
    v_ids := array(select unnest(v_ids) except select unnest(app.area_off_branch_ids(v_def.area)));
  end if;
  return v_ids;
end;
$$;

-- May this person also download it? "Export data" is for every report, "Download" for one report.
create function app.report_may_download(p_key text) returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select app.report_may_open(p_key)
     and (app.has_permission('insights.export_data') or app.has_permission('reports.' || p_key || '.export'))
$$;

-- The Reports page opens for "View reports", for "View money reports", and for a person who was given
-- single reports only.
create function app.report_page_opens() returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select app.current_tenant_id() is not null and not coalesce(app.session_is_ai_connector(), false)
     and (app.has_permission('insights.view_reports') or app.has_permission('insights.view_money_reports')
          or exists (select 1 from app.reports r cross join lateral unnest(r.permission_keys) k where k like 'reports.%' and app.has_permission(k)))
$$;

-- What the ids in an answer are called. Only colleagues this person may see have a name in it.
create function app.report_names(p_tenant_id uuid) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(x.id, x.name), '{}'::jsonb) from (
    select d.id, d.full_name as name from public.staff_directory() d
    union all select b.id, b.name from public.branches b where b.tenant_id = p_tenant_id
    union all select w.id, w.display_name from public.workspaces w where w.tenant_id = p_tenant_id
    union all select s.id, s.name from public.workspace_stages s where s.tenant_id = p_tenant_id
    union all select m.id, m.name from public.payment_modes m where m.tenant_id = p_tenant_id
    union all select e.id, e.name from public.external_drivers e where e.tenant_id = p_tenant_id
    union all select p.id, p.name from public.payment_profiles p where p.tenant_id = p_tenant_id
    union all select c.id, c.name from public.job_cancel_categories c where c.tenant_id = p_tenant_id
    union all select l.id, l.label from public.choice_lists l where l.tenant_id = p_tenant_id
  ) x
$$;

-- What the person asked for, checked: dates, locations, workspaces, person, stages, payment modes.
-- Null when it asks for something this person may not have, or makes no sense.
create function app.report_filters(p_key text, p_filters jsonb) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def     app.reports;
  v_f       jsonb := coalesce(p_filters, '{}'::jsonb);
  v_tenant  uuid := app.current_tenant_id();
  v_tz      text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_allowed uuid[];
  v_scope   uuid[];
  v_branch  uuid;
  v_type    text;
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.report_key is null or v_tenant is null or jsonb_typeof(v_f) <> 'object' then
    return null;
  end if;
  select coalesce(ts.time_zone, 'Asia/Kolkata') into v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_today := (now() at time zone v_tz)::date;

  -- Dates come as 2026-12-31 and nothing else.
  if exists (select 1 from unnest(array[v_f ->> 'day', v_f ->> 'from', v_f ->> 'to']) d where d <> '' and d !~ '^\d{4}-\d{2}-\d{2}$') then
    return null;
  end if;
  if v_def.date_kind = 'day' then
    v_from := coalesce(nullif(v_f ->> 'day', '')::date, v_today);
    v_to := v_from;
  elsif v_def.date_kind = 'now' then
    v_from := v_today;
    v_to := v_today;
  elsif nullif(v_f ->> 'period', '') is not null then
    -- A moving period, as an own report keeps it.
    v_to := v_today;
    v_from := case v_f ->> 'period'
      when 'today' then v_today
      when 'last_7' then v_today - 6
      when 'last_30' then v_today - 29
      when 'this_month' then date_trunc('month', v_today)::date
      when 'last_month' then (date_trunc('month', v_today) - interval '1 month')::date
      when 'this_year' then date_trunc('year', v_today)::date
      when 'all' then date '2000-01-01' end;
    if v_from is null then
      return null;
    end if;
    if v_f ->> 'period' = 'last_month' then
      v_to := date_trunc('month', v_today)::date - 1;
    end if;
  else
    v_to := coalesce(nullif(v_f ->> 'to', '')::date, v_today);
    v_from := coalesce(nullif(v_f ->> 'from', '')::date, v_to - 29);
    -- Five years at most, or all time.
    if v_from > v_to or (v_to - v_from > 1826 and v_from <> date '2000-01-01') then
      return null;
    end if;
  end if;

  -- One location, or all locations of one type for a person who may compare them. Types are never
  -- added up (Phase 2 section 11.1).
  v_allowed := app.report_branch_ids(p_key);
  if cardinality(v_allowed) = 0 then
    return null;
  end if;
  if v_def.is_company_wide then
    v_scope := v_allowed;
  else
    v_branch := nullif(v_f ->> 'branch_id', '')::uuid;
    if v_branch is not null then
      if not v_branch = any (v_allowed) then
        return null;
      end if;
    elsif cardinality(v_allowed) > 1 and app.can_compare_branches() then
      v_type := nullif(v_f ->> 'type_label', '');
      if v_type is null then
        select b.type_label into v_type from public.branches b
        where b.tenant_id = v_tenant and b.id = any (v_allowed)
        group by b.type_label order by count(*) desc, b.type_label limit 1;
      end if;
      v_scope := array(select b.id from public.branches b
                       where b.tenant_id = v_tenant and b.id = any (v_allowed) and b.type_label = v_type);
      if cardinality(v_scope) = 0 then
        return null;
      end if;
    else
      select b.id into v_branch from public.branches b
      where b.tenant_id = v_tenant and b.id = any (v_allowed) order by b.is_active desc, b.name, b.id limit 1;
    end if;
    v_scope := coalesce(v_scope, array[v_branch]);
  end if;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz,
    'branch_id', v_branch, 'type_label', v_type, 'branch_ids', to_jsonb(v_scope),
    'workspace_ids', case when v_def.workspace_expr is not null then app.report_id_list(v_f -> 'workspace_ids') end,
    'stage_ids', case when v_def.stage_expr is not null then app.report_id_list(v_f -> 'stage_ids') end,
    'mode_ids', case when v_def.mode_expr is not null then app.report_id_list(v_f -> 'mode_ids') end,
    'staff_id', case when v_def.staff_where is not null then nullif(v_f ->> 'staff_id', '')::uuid end,
    'customer_id', nullif(v_f ->> 'customer_id', '')::uuid);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or invalid_parameter_value then
    return null;
end;
$$;

-- A list of ids as sent, or null for "all". At most 200.
create function app.report_id_list(p_list jsonb) returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_list is null or jsonb_typeof(p_list) = 'null' or (jsonb_typeof(p_list) = 'array' and jsonb_array_length(p_list) = 0) then
    return null;
  end if;
  if jsonb_typeof(p_list) <> 'array' or jsonb_array_length(p_list) > 200 then
    raise exception 'Not a list of ids.' using errcode = '22023';
  end if;
  return (select jsonb_agg(x::uuid) from jsonb_array_elements_text(p_list) x);
end;
$$;

-- Puts a report together for this person: the columns they may see and the two statements that read
-- the rows and the total row. p_columns: an own report's columns, in its order.
create function app.report_plan(p_key text, p_filters jsonb, p_columns text[] default null) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def      app.reports;
  v_f        jsonb;
  v_money    boolean;
  v_customer boolean;
  v_one      boolean;
  v_where    text;
  v_group    text;
  v_select   text := '';
  v_values   text := '';
  v_totals   text := '';
  v_cols     jsonb := '[]'::jsonb;
  v_expr     text;
  v_c        record;
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.kind is distinct from 'table' then
    return null;
  end if;
  v_f := app.report_filters(p_key, p_filters);
  if v_f is null then
    return null;
  end if;
  v_money := app.has_permission('insights.view_money_reports');
  -- Through the order board only where it is open: at every location of this answer.
  v_customer := app.permission_scope('customers.view') = 'full'
             or array(select jsonb_array_elements_text(v_f -> 'branch_ids')::uuid) <@ app.branch_ids_with('jobs.view_queue');
  v_one := jsonb_array_length(v_f -> 'branch_ids') = 1;

  for v_c in
    select c.* from app.report_columns c
    where c.report_key = p_key
      and (p_columns is null or c.column_key = any (p_columns))
      and (c.guard is distinct from 'money' or v_money)
      and ((c.guard is distinct from 'customer' and c.value_type not in ('customer', 'phone')) or v_customer)
      -- One location: its name is above the table, not on every row.
      and (c.value_type <> 'branch' or not v_one or p_columns is not null)
    order by case when p_columns is null then c.sort_order else array_position(p_columns, c.column_key) end
  loop
    v_expr := case v_c.value_type
      when 'person' then format('case when (%1$s) is null then null else coalesce($11 ->> (%1$s)::text, '''') end', v_c.expr)
      -- A list of names; '' for each colleague this person may not see, as in a single name.
      when 'people' then format('(select jsonb_agg(distinct coalesce($11 ->> u.x::text, '''')) from unnest(%s) u(x) where u.x is not null)', v_c.expr)
      when 'name' then format('$11 ->> (%s)::text', v_c.expr)
      when 'branch' then format('$11 ->> (%s)::text', v_c.expr)
      when 'phone' then format('app.report_phone(%s, $12)', v_c.expr)
      else v_c.expr end;
    v_select := v_select || format(', %s as %I', v_expr, v_c.column_key);
    v_values := v_values || format(', q.%I', v_c.column_key);
    if v_c.total is not null then
      v_totals := v_totals || format(', %L, %s', v_c.column_key,
        case v_c.total when 'sum' then format('coalesce(sum(%s), 0)', v_c.expr) when 'same' then v_c.expr else v_c.total end);
    end if;
    v_cols := v_cols || jsonb_strip_nulls(jsonb_build_object('key', v_c.column_key, 'type', v_c.value_type, 'choice', v_c.choice_key));
  end loop;
  if v_cols = '[]'::jsonb then
    return null;
  end if;

  -- Rows are grouped by every grouping column, the location too when its column is left out.
  v_group := (select string_agg(c.expr, ', ' order by c.sort_order) from app.report_columns c where c.report_key = p_key and c.is_group);
  v_where := concat_ws(' and ', 'true', v_def.base_where,
    case when v_def.branch_expr is not null then format('%s = any ($2)', v_def.branch_expr) end,
    case when v_f ->> 'workspace_ids' is not null then format('%s = any ($7)', v_def.workspace_expr) end,
    case when v_f ->> 'staff_id' is not null then v_def.staff_where end,
    case when v_f ->> 'stage_ids' is not null then format('%s = any ($9)', v_def.stage_expr) end,
    case when v_f ->> 'mode_ids' is not null then format('%s = any ($10)', v_def.mode_expr) end);

  return v_f || jsonb_build_object(
    'columns', v_cols,
    'rows_sql', format('select %s from %s where %s%s order by %s',
                       substr(v_select, 3), v_def.source, v_where, coalesce(' group by ' || v_group, ''), v_def.order_by),
    'values_sql', substr(v_values, 3),
    'totals_sql', case when v_group is null
      then format('select count(*), jsonb_build_object(%s) from %s where %s', substr(v_totals, 3), v_def.source, v_where)
      else format('select (select count(*) from (select 1 from %1$s where %2$s group by %3$s) g), jsonb_build_object(%4$s) from %1$s where %2$s',
                  v_def.source, v_where, v_group, substr(v_totals, 3)) end);
end;
$$;

-- The values a plan's statements read as $1 to $14.
create type app.report_args as (
  tenant_id uuid, branch_ids uuid[], from_day date, to_day date, from_at timestamptz, to_at timestamptz, workspace_ids uuid[],
  staff_id uuid, stage_ids uuid[], mode_ids uuid[], names jsonb, mask_phones boolean, time_zone text, today date);

create function app.report_plan_args(p_plan jsonb) returns app.report_args
language sql
stable
security definer
set search_path = ''
as $$
  select row(
    app.current_tenant_id(),
    array(select x::uuid from jsonb_array_elements_text(p_plan -> 'branch_ids') x),
    (p_plan ->> 'from')::date,
    (p_plan ->> 'to')::date,
    ((p_plan ->> 'from')::date)::timestamp at time zone (p_plan ->> 'time_zone'),
    ((p_plan ->> 'to')::date + 1)::timestamp at time zone (p_plan ->> 'time_zone'),
    (select array_agg(x::uuid) from jsonb_array_elements_text(nullif(p_plan -> 'workspace_ids', 'null'::jsonb)) x),
    (p_plan ->> 'staff_id')::uuid,
    (select array_agg(x::uuid) from jsonb_array_elements_text(nullif(p_plan -> 'stage_ids', 'null'::jsonb)) x),
    (select array_agg(x::uuid) from jsonb_array_elements_text(nullif(p_plan -> 'mode_ids', 'null'::jsonb)) x),
    app.report_names(app.current_tenant_id()),
    coalesce((select (to_jsonb(ts) ->> 'mask_phones')::boolean from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id()), false),
    p_plan ->> 'time_zone',
    (p_plan ->> 'today')::date)::app.report_args
$$;

-- Runs one of the plan's statements with the values of the plan.
create function app.report_execute(p_plan jsonb, p_sql text, out n bigint, out v jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  a app.report_args := app.report_plan_args(p_plan);
begin
  execute p_sql into n, v
  using a.tenant_id, a.branch_ids, a.from_day, a.to_day, a.from_at, a.to_at, a.workspace_ids, a.staff_id, a.stage_ids, a.mode_ids,
        a.names, a.mask_phones, a.time_zone, a.today;
end;
$$;

-- One page of a report, with the true number of rows and the total row of the whole report.
create function app.report_page(p_plan jsonb, p_page integer, p_size integer) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_size   integer := least(greatest(coalesce(p_size, 50), 1), 200);
  v_page   integer := greatest(coalesce(p_page, 1), 1);
  v_count  bigint;
  v_totals jsonb;
  v_rows   jsonb;
  v_n      bigint;
begin
  if p_plan is null then
    return null;
  end if;
  select e.n, e.v into v_count, v_totals from app.report_execute(p_plan, p_plan ->> 'totals_sql') e;
  -- A page past the end shows the last one.
  v_page := least(v_page, greatest(1, ceil(v_count::numeric / v_size)::integer));
  select e.n, e.v into v_n, v_rows from app.report_execute(p_plan, format(
    'select count(*), coalesce(jsonb_agg(jsonb_build_array(%s) order by q._n), ''[]''::jsonb)
     from (select row_number() over () as _n, r.* from (%s limit %s offset %s) r) q',
    p_plan ->> 'values_sql', p_plan ->> 'rows_sql', v_size, (v_page - 1) * v_size)) e;
  return (p_plan - 'rows_sql' - 'totals_sql' - 'values_sql')
    || jsonb_build_object('kind', 'table', 'rows', v_rows, 'totals', v_totals, 'count', v_count,
                          'page', v_page, 'size', v_size, 'as_of', now());
end;
$$;

-- A report as the signed-in person may see it. Null when they may not.
create function public.report_run(p_key text, p_filters jsonb default '{}'::jsonb, p_page integer default 1, p_size integer default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def app.reports;
  v_f   jsonb;
  v_out jsonb;
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.report_key is null or v_def.is_base or not app.report_may_open(p_key) then
    return null;
  end if;
  if v_def.kind = 'table' then
    return app.report_page(app.report_plan(p_key, p_filters), p_page, p_size);
  end if;
  v_f := app.report_filters(p_key, p_filters);
  if v_f is null then
    return null;
  end if;
  if v_def.kind = 'sections' then
    v_out := app.report_customer_sections((v_f ->> 'customer_id')::uuid);
    return case when v_out is null then null else v_f || v_out || jsonb_build_object('kind', 'sections', 'as_of', now()) end;
  end if;
  execute format('select public.%I($1, $2, $3, $4)', 'report_' || p_key) into v_out
    using (v_f ->> 'from')::date, (v_f ->> 'to')::date, (v_f ->> 'branch_id')::uuid, v_f ->> 'type_label';
  return case when v_out is null then null else jsonb_build_object('kind', 'payload', 'payload', v_out, 'as_of', now(),
    'from', v_f -> 'from', 'to', v_f -> 'to', 'branch_id', v_f -> 'branch_id', 'type_label', v_f -> 'type_label', 'time_zone', v_f -> 'time_zone') end;
end;
$$;

-- The Reports page: what this person may open. Null for a person without any report permission.
create function public.report_list() returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.report_page_opens() then
    return null;
  end if;
  return jsonb_build_object(
    -- True when there is anything this person may download.
    'can_export', app.has_permission('insights.export_data') or exists (select 1 from app.reports r where not r.is_base and app.report_may_download(r.report_key)),
    'reports', coalesce((select jsonb_agg(jsonb_build_object('key', r.report_key, 'group', r.group_key) order by r.sort_order)
                         from app.reports r
                         where r.parent_key is null and not r.is_base and app.report_may_open(r.report_key)), '[]'::jsonb));
end;
$$;

-- What the filters of one report offer this person.
create function public.report_options(p_key text) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_def    app.reports;
  v_tenant uuid := app.current_tenant_id();
  v_ids    uuid[];
  v_root   text;
begin
  select * into v_def from app.reports r where r.report_key = p_key;
  if v_def.report_key is null or not app.report_may_open(p_key) then
    return null;
  end if;
  v_ids := app.report_branch_ids(p_key);
  v_root := coalesce(v_def.parent_key, v_def.report_key);
  return jsonb_build_object(
    'key', p_key, 'kind', v_def.kind, 'group', v_def.group_key, 'date_kind', v_def.date_kind,
    'can_export', app.report_may_download(p_key),
    'can_compare', not v_def.is_company_wide and app.can_compare_branches() and cardinality(v_ids) > 1,
    'views', (select jsonb_agg(r.report_key order by r.sort_order) from app.reports r
              where (r.report_key = v_root or r.parent_key = v_root) and app.report_may_open(r.report_key)),
    'branches', case when v_def.is_company_wide or v_def.kind = 'sections' then '[]'::jsonb else (
      select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'type_label', b.type_label) order by b.name, b.id), '[]'::jsonb)
      from public.branches b where b.tenant_id = v_tenant and b.id = any (v_ids)) end,
    'workspaces', case when v_def.workspace_expr is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name), '[]'::jsonb)
      from public.workspaces w where w.tenant_id = v_tenant) end,
    'staff', case when v_def.staff_where is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.full_name) order by d.full_name, d.id), '[]'::jsonb)
      from public.staff_directory() d) end,
    'stages', case when v_def.stage_expr is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'workspace', w.display_name) order by w.sort_order, w.display_name, s.sort_order), '[]'::jsonb)
      from public.workspace_stages s join public.workspaces w on w.id = s.workspace_id where s.tenant_id = v_tenant) end,
    'modes', case when v_def.mode_expr is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.sort_order, m.name), '[]'::jsonb)
      from public.payment_modes m where m.tenant_id = v_tenant) end);
end;
$$;

revoke all on function app.report_phone(text, boolean), app.report_may_open(text), app.report_may_download(text), app.report_page_opens(), app.report_branch_ids(text), app.report_names(uuid),
  app.report_filters(text, jsonb), app.report_id_list(jsonb), app.report_plan(text, jsonb, text[]),
  app.report_plan_args(jsonb), app.report_execute(jsonb, text), app.report_page(jsonb, integer, integer)
  from public, anon, authenticated, service_role;
revoke all on function public.report_run(text, jsonb, integer, integer), public.report_list(), public.report_options(text) from public, anon;
grant execute on function public.report_run(text, jsonb, integer, integer), public.report_list(), public.report_options(text) to authenticated;
