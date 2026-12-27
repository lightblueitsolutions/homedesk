-- M7, recurring orders in the reports, on the dashboard and in the morning briefing (DL-6111).
--
-- One rule for all of them: a plan ends soon when it is not over and its last day is within 30 days
-- (in the briefing: within 7). They follow M5's report list and the locations a person may see.
set local lock_timeout = '5s';

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 then
    raise exception '% does not hold the text exactly once: %', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- One row per plan, for the reports and the dashboard. state: as stored, with 'ending' for an active
-- one that ends within 30 days.
create view app.fig_recurring with (security_invoker = true) as
select p.id as plan_id, p.tenant_id, p.branch_id, p.workspace_id, p.customer_id, p.plan_type, p.status, p.pause_kind, p.repeat_every, p.repeat_unit, p.day_of_month,
       p.first_on, p.next_on, p.ends_on, p.ended_at, p.signed_by_staff_id, p.declined_reason, p.call_back_on, p.expected_amount, p.created_at,
       p.status in ('awaiting_confirmation', 'active', 'paused') as is_running,
       case when p.status = 'active' and p.ends_on <= app.tenant_today(p.tenant_id) + 30 then 'ending' else p.status end as state
from public.recurring_plans p;
revoke all on app.fig_recurring from public, anon, authenticated;

insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by)
values
  ('recurring', 750, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', 'recurring_orders', null,
   'app.fig_recurring v', 'now', 'v.tenant_id = $1', false, 'v.branch_id', 'v.workspace_id', 'v.signed_by_staff_id = $8',
   'array_position(array[''awaiting_confirmation'', ''active'', ''ending'', ''paused'', ''declined'', ''expired'', ''cancelled''], v.state)'),
  ('recurring_list', 760, 'orders', 'recurring', 'table', '{insights.view_reports}', null, 'jobs', 'recurring_orders', null,
   'app.fig_recurring v left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'now', 'v.tenant_id = $1',
   false, 'v.branch_id', 'v.workspace_id', 'v.signed_by_staff_id = $8',
   'array_position(array[''awaiting_confirmation'', ''active'', ''ending'', ''paused'', ''declined'', ''expired'', ''cancelled''], v.state), v.ends_on, v.plan_id');
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('recurring', 1, 'state', 'choice', 'v.state', 'recurring_state', null, true, null),
  ('recurring', 2, 'plans', 'int', 'count(*)', null, 'same', false, null),
  ('recurring', 3, 'standing', 'int', 'count(*) filter (where v.plan_type = ''standing_order'')', null, 'same', false, null),
  ('recurring', 4, 'reminders', 'int', 'count(*) filter (where v.plan_type = ''reminder'')', null, 'same', false, null),
  ('recurring', 5, 'customers', 'int', 'count(distinct v.customer_id)', null, 'same', false, null),
  ('recurring_list', 1, 'state', 'choice', 'v.state', 'recurring_state', null, false, null),
  ('recurring_list', 2, 'customer', 'customer', 'c.name', null, null, false, null),
  ('recurring_list', 3, 'phone', 'phone', 'c.mobile', null, null, false, null),
  ('recurring_list', 4, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('recurring_list', 5, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('recurring_list', 6, 'plan_type', 'choice', 'v.plan_type', 'recurring_type', null, false, null),
  ('recurring_list', 7, 'every', 'int', 'v.repeat_every', null, null, false, null),
  ('recurring_list', 8, 'unit', 'choice', 'v.repeat_unit', 'repeat_unit', null, false, null),
  ('recurring_list', 9, 'first_day', 'date', 'v.first_on', null, null, false, null),
  ('recurring_list', 10, 'next_day', 'date', 'v.next_on', null, null, false, null),
  ('recurring_list', 11, 'last_day', 'date', 'v.ends_on', null, null, false, null),
  ('recurring_list', 12, 'signed_by', 'person', 'v.signed_by_staff_id', null, null, false, null),
  ('recurring_list', 13, 'declined_reason', 'choice', 'v.declined_reason', 'declined_reason', null, false, null),
  ('recurring_list', 14, 'call_back', 'date', 'v.call_back_on', null, null, false, null);

select pg_temp.swap('public.dashboard_more(date,date,uuid,uuid[])', '    v_groups := v_groups || v_one;
', '    v_area := array(select unnest(v_ids) except select unnest(app.area_off_branch_ids(''jobs'')));
    if app.module_on(v_tenant, ''recurring_orders'') and cardinality(v_area) > 0 then
      v_one := v_one || jsonb_build_object(''recurring'', (
        select jsonb_build_object(''active'', count(*) filter (where r.status = ''active''), ''paused'', count(*) filter (where r.status = ''paused''),
                                  ''waiting'', count(*) filter (where r.status = ''awaiting_confirmation''), ''ending'', count(*) filter (where r.state = ''ending''))
        from app.fig_recurring r where r.tenant_id = v_tenant and r.branch_id = any (v_area) and (p_workspace_ids is null or r.workspace_id = any (p_workspace_ids))));
    end if;
    v_groups := v_groups || v_one;
');

-- The briefing: how many end in the coming seven days, where the person sees the order figures. Only
-- for today: how it stood on an earlier morning is not kept.
select pg_temp.swap('app.briefing_page(date,boolean)', '    ''branches'', (
      select jsonb_agg(jsonb_build_object(''id'', b.id, ''name'', b.name)
', '    ''branches'', (
      select jsonb_agg(jsonb_build_object(''id'', b.id, ''name'', b.name)
          || case when b.id = any (v_orders) and not p_is_short and v_day = v_today and app.module_on(v_tenant, ''recurring_orders'') then
               (select jsonb_build_object(''plans_ending'', count(*)) from app.fig_recurring r
                where r.tenant_id = v_tenant and r.branch_id = b.id and r.is_running and r.ends_on between v_today and v_today + 7)
             else ''{}''::jsonb end
');
drop function pg_temp.swap(regprocedure, text, text);
