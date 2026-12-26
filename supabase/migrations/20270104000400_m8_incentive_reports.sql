-- Milestone 8: every report shows the amount to pay, and report 22, Incentive disputes (DL-6214). Tier C
-- (money). No stored business row is changed: only the report catalogue, which migrations write.
--
-- A dispute can change what is paid for a line. The line keeps the amount the rule gave, and the changed
-- amount stands beside it (DL-6202). The reports and the month-end statement added up the first one; now
-- they use the one rule for the amount to pay, as the screens and the payment do.

create function pg_temp.m8p_swap(p_function regprocedure, p_from text, p_to text, p_times integer) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> p_times then
    raise exception 'incentive reports: % has "%" % times, expected %', p_function, p_from, v_found, p_times;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

do $$
declare
  v_n integer;
begin
  update app.report_columns c set expr = replace(c.expr, 'v.amount', 'app.incentive_to_pay(v)')
  where c.report_key in ('incentives', 'incentives_lines', 'base_incentive_lines') and c.expr like '%v.amount%';
  get diagnostics v_n = row_count;
  if v_n <> 7 then
    raise exception 'incentive reports: % columns with an amount, expected 7', v_n;
  end if;
  update app.reports r set order_by = replace(r.order_by, 'v.amount', 'app.incentive_to_pay(v)')
  where r.report_key = 'incentives' and r.order_by like 'sum(v.amount)%';
  get diagnostics v_n = row_count;
  if v_n <> 1 then
    raise exception 'incentive reports: the order of the report by person was not found';
  end if;
end;
$$;

-- What the rule gave, beside a line whose amount a dispute changed.
update app.report_columns set sort_order = 9 where report_key = 'incentives_lines' and column_key = 'paid_at';
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('incentives_lines', 8, 'first_amount', 'money', 'case when v.override_amount is not null then v.amount end', null, null, false, null);

select pg_temp.m8p_swap('public.report_month_statement(date, date, uuid, text)', 'sum(l.amount)', 'sum(app.incentive_to_pay(l))', 2);

-- Report 22. The same people, locations and switches as the incentive report.
insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by) values
  ('incentive_disputes', 2200, 'staff', null, 'table', '{insights.view_money_reports}', null, 'earnings', null, 'app.earnings_branch_ids()',
   'public.incentive_disputes v join public.incentive_lines l on l.tenant_id = v.tenant_id and l.id = v.line_id
    join public.jobs j on j.tenant_id = l.tenant_id and j.id = l.job_id', 'range',
   'v.tenant_id = $1 and v.created_at >= $5 and v.created_at < $6',
   false, 'v.branch_id', 'l.workspace_id', 'v.staff_id = $8', 'v.created_at desc, v.id');
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('incentive_disputes', 1, 'raised_at', 'datetime', 'v.created_at', null, null, false, null),
  ('incentive_disputes', 2, 'person', 'person', 'v.staff_id', null, null, false, null),
  ('incentive_disputes', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('incentive_disputes', 4, 'order', 'order', 'j.job_number', null, null, false, null),
  ('incentive_disputes', 5, 'reason', 'text', 'v.reason', null, null, false, null),
  ('incentive_disputes', 6, 'state', 'choice', 'v.status', 'dispute_state', null, false, null),
  ('incentive_disputes', 7, 'first_amount', 'money', 'v.old_amount', null, 'sum', false, null),
  ('incentive_disputes', 8, 'new_amount', 'money', 'v.new_amount', null, null, false, null),
  ('incentive_disputes', 9, 'difference', 'money',
   'case v.status when ''changed'' then v.new_amount - v.old_amount when ''rejected'' then - v.old_amount when ''kept'' then 0 end', null, 'sum', false, null),
  ('incentive_disputes', 10, 'decided_by', 'person', 'v.decided_by', null, null, false, null),
  ('incentive_disputes', 11, 'decided_at', 'datetime', 'v.decided_at', null, null, false, null),
  ('incentive_disputes', 12, 'note', 'text', 'v.decision_note', null, null, false, null);
