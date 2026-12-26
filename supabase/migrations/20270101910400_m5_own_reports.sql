-- M5, reports: people's own reports (docs/reports.md section 4, DL-5816 to DL-5819).
-- An own report is a base, columns in the maker's order, filters and a name. It is read through the
-- same app.report_plan as every report, for the person who opens it: their locations, their columns.

-- Removed reports are kept, and their name is free again.
alter table public.saved_reports add column archived_at timestamptz;
create unique index saved_reports_live_name_uq on public.saved_reports (tenant_id, owner_staff_id, lower(name)) where archived_at is null;
drop index public.saved_reports_name_uq;
-- A removed report is no longer readable by the people it was shared with.
create policy saved_reports_not_removed on public.saved_reports as restrictive for select to authenticated
  using (archived_at is null or owner_staff_id = (select app.current_staff_id()) or (select app.is_platform_user()));

-- ---------------------------------------------------------------- the bases
insert into app.reports (report_key, sort_order, group_key, permission_keys, gate, area, branch_limit, source, date_kind, base_where,
                         is_company_wide, branch_expr, workspace_expr, staff_where, stage_expr, mode_expr, order_by, is_base) values
  ('base_jobs', 9010, 'orders', '{insights.view_reports}', null, 'jobs', null,
   'app.fig_orders v left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range',
   'v.tenant_id = $1 and v.created_at >= $5 and v.created_at < $6', false, 'v.branch_id', 'v.workspace_id',
   '(v.driver_staff_id = $8 or v.first_entry_by = $8 or exists (select 1 from public.job_assignments ja where ja.tenant_id = v.tenant_id
      and ja.job_id = v.job_id and ja.staff_id = $8 and ja.removed_at is null))',
   'v.stage_id', null, 'v.created_at desc, v.job_id', true),
  ('base_invoice_rows', 9020, 'money', '{insights.view_money_reports}', null, 'money', null,
   'public.invoice_rows v join public.jobs j on j.tenant_id = v.tenant_id and j.id = v.job_id
    left join public.customers c on c.tenant_id = v.tenant_id and c.id = j.customer_id', 'range',
   'v.tenant_id = $1 and v.business_date between $3 and $4', false, 'v.branch_id', 'j.workspace_id', 'v.created_by = $8',
   'j.stage_id', null, 'v.created_at desc, v.id', true),
  ('base_payments', 9030, 'money', '{insights.view_money_reports}', null, 'money', null,
   'app.fig_payments v left join public.jobs j on j.tenant_id = v.tenant_id and j.id = v.job_id
    left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range',
   'v.tenant_id = $1 and v.business_date between $3 and $4', false, 'v.branch_id', 'j.workspace_id',
   'v.collected_by_staff_id = $8', null, 'v.payment_mode_id', 'v.created_at desc, v.payment_id', true),
  ('base_customers', 9040, 'customers', '{insights.view_reports}', 'app.permission_scope(''customers.view'') = ''full''', 'jobs', null,
   -- A customer belongs to the company, so everyone is listed; orders and sales are those of the
   -- location chosen, never of several added up without "Compare all locations".
   'public.customers v', 'range', 'v.tenant_id = $1 and v.status = ''active'' and v.created_at >= $5 and v.created_at < $6',
   false, null, null, null, null, null, 'v.created_at desc, v.id', true),
  ('base_incentive_lines', 9050, 'staff', '{insights.view_money_reports}', null, 'earnings', 'app.earnings_branch_ids()',
   'public.incentive_lines v join public.jobs j on j.tenant_id = v.tenant_id and j.id = v.job_id
    join public.incentive_rules r on r.tenant_id = v.tenant_id and r.id = v.rule_id', 'range',
   'v.tenant_id = $1 and v.earned_on between $3 and $4', false, 'v.branch_id', 'v.workspace_id', 'v.staff_id = $8', null, null,
   'v.earned_on desc, v.created_at desc, v.id', true);

insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, guard) values
  ('base_jobs', 1, 'job_number', 'order', 'v.job_number', null, null, null),
  ('base_jobs', 2, 'entered', 'datetime', 'v.created_at', null, null, null),
  ('base_jobs', 3, 'branch', 'branch', 'v.branch_id', null, null, null),
  ('base_jobs', 4, 'workspace', 'name', 'v.workspace_id', null, null, null),
  ('base_jobs', 5, 'stage', 'name', 'v.stage_id', null, null, null),
  ('base_jobs', 6, 'customer', 'customer', 'c.name', null, null, null),
  ('base_jobs', 7, 'phone', 'phone', 'c.mobile', null, null, null),
  ('base_jobs', 8, 'source', 'choice', 'v.order_source', 'order_source', null, null),
  ('base_jobs', 9, 'due', 'date', 'v.due_on', null, null, null),
  ('base_jobs', 10, 'entered_by', 'person', 'v.first_entry_by', null, null, null),
  ('base_jobs', 11, 'driver', 'people', 'array[v.driver_staff_id, v.external_driver_id]', null, null, null),
  ('base_jobs', 12, 'completed', 'datetime', 'v.completed_at', null, null, null),
  ('base_jobs', 13, 'completed_by', 'person', 'v.completed_by', null, null, null),
  ('base_jobs', 14, 'cancelled', 'datetime', 'v.cancelled_at', null, null, null),
  ('base_jobs', 15, 'reason', 'choice', 'case when v.cancel_reason = ''category'' then coalesce($11 ->> v.cancel_category_id::text, v.cancel_reason) else v.cancel_reason end', 'cancel_reason', null, null),
  ('base_jobs', 16, 'sales', 'money', 'case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null else v.sales_amount end', null, 'sum', 'money'),
  ('base_jobs', 17, 'fee', 'money', 'case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null
     else (select s.fee_share from app.fig_fee_shares s where s.tenant_id = v.tenant_id and s.job_id = v.job_id) end', null, 'sum', 'money'),

  ('base_invoice_rows', 1, 'day', 'date', 'v.business_date', null, null, null),
  ('base_invoice_rows', 2, 'number', 'text', 'v.invoice_number', null, null, null),
  ('base_invoice_rows', 3, 'job_number', 'order', 'j.job_number', null, null, null),
  ('base_invoice_rows', 4, 'branch', 'branch', 'v.branch_id', null, null, null),
  ('base_invoice_rows', 5, 'workspace', 'name', 'j.workspace_id', null, null, null),
  ('base_invoice_rows', 6, 'customer', 'customer', 'c.name', null, null, null),
  ('base_invoice_rows', 7, 'what', 'choice', 'v.row_kind', 'bill_kind', null, null),
  ('base_invoice_rows', 8, 'amount', 'money', 'v.amount', null, 'sum', null),
  ('base_invoice_rows', 9, 'note', 'text', 'v.reason', null, null, null),
  ('base_invoice_rows', 10, 'entered_by', 'person', 'v.created_by', null, null, null),
  ('base_invoice_rows', 11, 'stage', 'name', 'j.stage_id', null, null, null),

  ('base_payments', 1, 'day', 'date', 'v.business_date', null, null, null),
  ('base_payments', 2, 'job_number', 'order', 'j.job_number', null, null, null),
  ('base_payments', 3, 'branch', 'branch', 'v.branch_id', null, null, null),
  ('base_payments', 4, 'workspace', 'name', 'j.workspace_id', null, null, null),
  ('base_payments', 5, 'customer', 'customer', 'c.name', null, null, null),
  ('base_payments', 6, 'what', 'choice', 'v.kind', 'payment_kind', null, null),
  ('base_payments', 7, 'mode', 'name', 'v.payment_mode_id', null, null, null),
  ('base_payments', 8, 'received', 'money', 'v.received_amount', null, 'sum', null),
  ('base_payments', 9, 'tips', 'money', 'v.tip_amount', null, 'sum', null),
  ('base_payments', 10, 'collected_by', 'person', 'coalesce(v.collected_by_staff_id, v.collected_by_external_driver_id)', null, null, null),
  ('base_payments', 11, 'reference', 'text', 'v.reference', null, null, null),
  ('base_payments', 12, 'note', 'text', 'v.reason', null, null, null),
  ('base_payments', 13, 'entered_by', 'person', 'v.created_by', null, null, null),

  ('base_customers', 1, 'customer', 'customer', 'v.name', null, null, null),
  ('base_customers', 2, 'phone', 'phone', 'v.mobile', null, null, null),
  ('base_customers', 3, 'other_phone', 'phone', 'v.alternate_phone', null, null, null),
  ('base_customers', 4, 'since', 'datetime', 'v.created_at', null, null, null),
  ('base_customers', 5, 'found_by', 'choice', 'v.source', 'customer_source', null, null),
  ('base_customers', 6, 'vip', 'choice', 'case when v.is_vip then ''yes'' else ''no'' end', 'yes_no', null, null),
  ('base_customers', 7, 'branch', 'branch', 'case when v.preferred_branch_id = any ((select app.visible_branch_ids_for(''insights''))::uuid[]) then v.preferred_branch_id end', null, null, null),
  ('base_customers', 8, 'last_order', 'datetime', '(select max(o.created_at) from app.fig_orders o where o.tenant_id = v.tenant_id and o.customer_id = v.id and o.branch_id = any ($2))', null, null, null),
  ('base_customers', 9, 'orders', 'int', '(select count(*) from app.fig_orders o where o.tenant_id = v.tenant_id and o.customer_id = v.id and o.branch_id = any ($2))', null, 'sum', null),
  ('base_customers', 10, 'sales', 'money', '(select coalesce(sum(o.sales_amount), 0) from app.fig_orders o where o.tenant_id = v.tenant_id and o.customer_id = v.id and o.branch_id = any ($2)
     and not o.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]))', null, 'sum', 'money'),
  ('base_customers', 11, 'entered_by', 'person', 'v.created_by', null, null, null),

  ('base_incentive_lines', 1, 'day', 'date', 'v.earned_on', null, null, null),
  ('base_incentive_lines', 2, 'person', 'person', 'v.staff_id', null, null, null),
  ('base_incentive_lines', 3, 'branch', 'branch', 'v.branch_id', null, null, null),
  ('base_incentive_lines', 4, 'workspace', 'name', 'v.workspace_id', null, null, null),
  ('base_incentive_lines', 5, 'job_number', 'order', 'j.job_number', null, null, null),
  ('base_incentive_lines', 6, 'rule', 'text', 'r.rule_name', null, null, null),
  ('base_incentive_lines', 7, 'state', 'choice', 'v.status', 'incentive_state', null, null),
  ('base_incentive_lines', 8, 'amount', 'money', 'v.amount', null, 'sum', null),
  ('base_incentive_lines', 9, 'paid_at', 'datetime', 'v.settled_at', null, null, null);

-- ---------------------------------------------------------------- reading
-- The columns of a base this person may choose.
create function app.own_report_columns(p_base text) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', c.column_key, 'type', c.value_type, 'choice', c.choice_key)) order by c.sort_order), '[]'::jsonb)
  from app.report_columns c
  where c.report_key = 'base_' || p_base
    and (c.guard is distinct from 'money' or app.has_permission('insights.view_money_reports'))
    and ((c.guard is distinct from 'customer' and c.value_type not in ('customer', 'phone'))
         or app.permission_scope('customers.view') = 'full' or app.has_permission('jobs.view_queue'))
$$;

-- A saved report this person may open: their own, or shared with their role. Never another company's.
create function app.own_report_find(p_id uuid) returns public.saved_reports
language sql
stable
security definer
set search_path = ''
as $$
  select s from public.saved_reports s
  where s.id = p_id and s.tenant_id = app.current_tenant_id() and s.archived_at is null
    and (s.owner_staff_id = app.current_staff_id() or app.current_role_id() = any (s.shared_role_ids))
    and app.report_may_open('base_' || s.base)
$$;

-- The plan of an own report for the person who opens it. What they pick on the page wins over what is
-- kept; a kept location the reader does not have falls back to their own.
create function app.own_report_plan(p_id uuid, p_filters jsonb) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_s public.saved_reports := app.own_report_find(p_id);
  v_f jsonb;
  v_p jsonb;
begin
  if v_s.id is null then
    return null;
  end if;
  v_f := v_s.filters;
  if nullif(v_f ->> 'branch_id', '') is not null and not (v_f ->> 'branch_id')::uuid = any (app.report_branch_ids('base_' || v_s.base)) then
    v_f := v_f - 'branch_id';
  end if;
  if coalesce(p_filters, '{}'::jsonb) ?| array['from', 'to', 'period'] then
    v_f := v_f - 'period' - 'from' - 'to';
  end if;
  if coalesce(p_filters, '{}'::jsonb) ?| array['branch_id', 'type_label'] then
    v_f := v_f - 'branch_id' - 'type_label';
  end if;
  v_p := app.report_plan('base_' || v_s.base, v_f || coalesce(p_filters, '{}'::jsonb), array(select jsonb_array_elements_text(v_s.columns)));
  return case when v_p is null then null
              else v_p || jsonb_build_object('name', v_s.name, 'base', v_s.base, 'is_mine', v_s.owner_staff_id = app.current_staff_id()) end;
end;
$$;

create function public.own_report_run(p_id uuid, p_filters jsonb default '{}'::jsonb, p_page integer default 1, p_size integer default 50)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select app.report_page(app.own_report_plan(p_id, p_filters), p_page, p_size)
$$;

-- While it is being made: the same reader, nothing saved.
create function public.own_report_preview(p_base text, p_columns text[], p_filters jsonb default '{}'::jsonb, p_page integer default 1, p_size integer default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.report_may_open('base_' || p_base) or not coalesce((select r.is_base from app.reports r where r.report_key = 'base_' || p_base), false)
     or coalesce(cardinality(p_columns), 0) not between 1 and 40 then
    return null;
  end if;
  return app.report_page(app.report_plan('base_' || p_base, p_filters, p_columns), p_page, p_size);
end;
$$;

create function public.own_report_list() returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me uuid := app.current_staff_id();
begin
  if app.current_tenant_id() is null or coalesce(app.session_is_ai_connector(), false)
     or not (app.has_permission('insights.view_reports') or app.has_permission('insights.view_money_reports')) then
    return null;
  end if;
  return (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', s.id, 'name', s.name, 'base', s.base, 'is_mine', s.owner_staff_id = v_me,
      'made_by', case when s.owner_staff_id <> v_me then d.full_name end,
      'columns', case when s.owner_staff_id = v_me then s.columns end,
      'filters', case when s.owner_staff_id = v_me then s.filters end,
      'shared_role_ids', case when s.owner_staff_id = v_me then to_jsonb(s.shared_role_ids) end)) order by lower(s.name), s.id), '[]'::jsonb)
    from public.saved_reports s left join public.staff_directory() d on d.id = s.owner_staff_id
    where s.tenant_id = app.current_tenant_id() and s.archived_at is null
      and (s.owner_staff_id = v_me or app.current_role_id() = any (s.shared_role_ids))
      and app.report_may_open('base_' || s.base));
end;
$$;

create function public.own_report_options() returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if app.current_tenant_id() is null or coalesce(app.session_is_ai_connector(), false)
     or not (app.has_permission('insights.view_reports') or app.has_permission('insights.view_money_reports')) then
    return null;
  end if;
  return jsonb_build_object(
    'bases', (select coalesce(jsonb_agg(jsonb_build_object('base', substr(r.report_key, 6), 'columns', app.own_report_columns(substr(r.report_key, 6)))
                                        order by r.sort_order), '[]'::jsonb)
              from app.reports r where r.is_base and app.report_may_open(r.report_key)),
    'roles', (select coalesce(jsonb_agg(jsonb_build_object('id', ro.id, 'name', ro.name) order by ro.name, ro.id), '[]'::jsonb)
              from public.roles ro where ro.tenant_id = app.current_tenant_id() and ro.is_active));
end;
$$;

-- ---------------------------------------------------------------- saving
create function app.own_report_save(p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_base    text := p_args ->> 'base';
  v_name    text := btrim(regexp_replace(coalesce(p_args ->> 'name', ''), '\s+', ' ', 'g'));
  v_cols    text[];
  v_roles   uuid[];
  v_filters jsonb := coalesce(p_args -> 'filters', '{}'::jsonb);
  v_id      uuid;
begin
  if not coalesce((select r.is_base from app.reports r where r.report_key = 'base_' || v_base), false) then
    perform app.admin_fail('value_invalid', 'Unknown base.', '22023');
  end if;
  if not app.report_may_open('base_' || v_base) then
    perform app.admin_fail('not_allowed', 'You may not make this report.', '42501');
  end if;
  if char_length(v_name) not between 2 and 80 then
    perform app.admin_fail('name_invalid', 'The name needs 2 to 80 letters.', '22023');
  end if;
  begin
    v_cols := array(select jsonb_array_elements_text(p_args -> 'columns'));
    v_roles := array(select distinct x::uuid from jsonb_array_elements_text(coalesce(p_args -> 'shared_role_ids', '[]'::jsonb)) x);
    v_id := nullif(p_args ->> 'id', '')::uuid;
  exception when invalid_text_representation or invalid_parameter_value then
    perform app.admin_fail('value_invalid', 'Not a report.', '22023');
  end;
  if cardinality(v_cols) not between 1 and 40
     or cardinality(v_cols) <> (select count(distinct c) from unnest(v_cols) c)
     or exists (select 1 from unnest(v_cols) c where not app.own_report_columns(v_base) @> jsonb_build_array(jsonb_build_object('key', c))) then
    perform app.admin_fail('value_invalid', 'Unknown column.', '22023');
  end if;
  if cardinality(v_roles) > 50
     or cardinality(v_roles) <> (select count(*) from public.roles r where r.tenant_id = v_tenant and r.id = any (v_roles)) then
    perform app.admin_fail('value_invalid', 'Unknown role.', '22023');
  end if;
  -- Only known filters are kept, and they must make sense for the person saving.
  if jsonb_typeof(v_filters) <> 'object' or app.report_filters('base_' || v_base, v_filters) is null then
    perform app.admin_fail('value_invalid', 'Unknown filter.', '22023');
  end if;
  v_filters := (select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from jsonb_each(v_filters) e(k, v)
                where k in ('from', 'to', 'period', 'branch_id', 'type_label', 'workspace_ids', 'stage_ids', 'mode_ids', 'staff_id')
                  and v not in ('null'::jsonb, '""'::jsonb, '[]'::jsonb));
  begin
    if v_id is null then
      insert into public.saved_reports (tenant_id, owner_staff_id, name, base, columns, filters, shared_role_ids, created_by)
      values (v_tenant, v_me, v_name, v_base, to_jsonb(v_cols), v_filters, v_roles, v_me)
      returning id into v_id;
    else
      update public.saved_reports s set name = v_name, base = v_base, columns = to_jsonb(v_cols), filters = v_filters, shared_role_ids = v_roles
      where s.id = v_id and s.tenant_id = v_tenant and s.owner_staff_id = v_me and s.archived_at is null;
      if not found then
        perform app.admin_fail('not_found', 'This report is not yours.', 'P0002');
      end if;
    end if;
  exception when unique_violation then
    perform app.admin_fail('name_taken', 'You already have a report with this name.', '23505');
  end;
  return jsonb_build_object('id', v_id);
end;
$$;

create function app.own_report_remove(p_id text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.saved_reports s set archived_at = now()
  where s.id::text = p_id and s.tenant_id = app.current_tenant_id() and s.owner_staff_id = app.current_staff_id() and s.archived_at is null;
  if not found then
    perform app.admin_fail('not_found', 'This report is not yours.', 'P0002');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- The server step of the Reports page. Saves come through public.keyed_action with a one-time key.
create function public.reports_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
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
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return null;
end;
$$;

revoke all on function app.own_report_columns(text), app.own_report_find(uuid), app.own_report_plan(uuid, jsonb), app.own_report_save(jsonb), app.own_report_remove(text)
  from public, anon, authenticated, service_role;
revoke all on function public.own_report_run(uuid, jsonb, integer, integer), public.own_report_preview(text, text[], jsonb, integer, integer),
  public.own_report_list(), public.own_report_options() from public, anon;
grant execute on function public.own_report_run(uuid, jsonb, integer, integer), public.own_report_preview(text, text[], jsonb, integer, integer),
  public.own_report_list(), public.own_report_options() to authenticated;
revoke all on function public.reports_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.reports_action(uuid, inet, text, jsonb) to service_role;
