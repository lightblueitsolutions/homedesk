-- Milestone 8: the incentive for whoever signed a customer up for a recurring order (Phase 2 sections
-- 9.2 and 9.4; DL-6210 to DL-6213): the first and later amounts, the window, the end of the plan, a
-- signer who left, and the Super Admin's one decision to let it go on.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql
select no_plan();
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Not in this test', due_on = null where ended_at is null;

update public.staff_profiles sp set full_name = x.n from (values (:a_owner::uuid, 'Owner'), (:a_manager::uuid, 'Manager'), (:a_reception::uuid, 'Reception')) x(id, n) where sp.id = x.id;

create function pg_temp.etry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.earnings_action(v_session, '198.51.100.78'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z0-9_]+(,[a-z0-9_]+)*$' then v_hint else v_state || ' ' || sqlerrm end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- The order of a plan for its nth date, as the run makes it.
create function pg_temp.order_of(p_plan uuid, p_n integer) returns uuid language plpgsql as $$
declare v_plan public.recurring_plans; v_on date;
begin
  select * into v_plan from public.recurring_plans where id = p_plan;
  select d into v_on from app.recurring_dates(v_plan, v_plan.first_on, v_plan.ends_on) d order by d offset p_n - 1 limit 1;
  return coalesce((select id from public.jobs where recurring_plan_id = p_plan and recurring_for_on = v_on), app.recurring_place(v_plan, v_on, v_on));
end;
$$;
create function pg_temp.done(p_job uuid, p_at timestamptz default clock_timestamp()) returns text language plpgsql as $$
begin
  update public.jobs j set stage_id = (select id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed' order by sort_order limit 1),
                           stage_changed_at = p_at, completed_at = p_at, completed_by = 'd1c00000-0000-4000-8000-000000000002' where j.id = p_job;
  return pg_temp.pays(p_job);
end;
$$;
-- Who has what for this order now: "name amount state".
create function pg_temp.pays(p_job uuid) returns text language sql as $$
  select coalesce(string_agg(sp.full_name || ' ' || trim_scale(app.incentive_to_pay(l)) || ' ' || l.status, ', ' order by l.created_at, app.incentive_to_pay(l) desc), '-')
  from public.incentive_lines l join public.staff_profiles sp on sp.id = l.staff_id where l.job_id = p_job and l.status <> 'rejected' $$;
create function pg_temp.done_n(p_plan uuid, p_n integer) returns text language sql as $$ select pg_temp.done(pg_temp.order_of(p_plan, p_n)) $$;

create function pg_temp.rule(p_more jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('rule_name', 'Signed up a recurring order', 'workspace_ids', jsonb_build_array((pg_temp.form() ->> 'workspace_id')), 'who_earns', 'plan_signer',
    'basis', 'plan_orders', 'first_amount', '50', 'later_amount', '20', 'active_from', '2020-01-01') || p_more $$;

-- ================================================================================= 1. the rule
select is(pg_temp.etry(:a_reception, 'save_rule', pg_temp.rule()), 'not_allowed', 'only who manages the rules makes one');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"first_amount": "0", "later_amount": "0"}')), 'amount_invalid', 'one of the two amounts is above zero');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"first_amount": "-5"}')), 'amount_invalid', 'no amount is below zero');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule() - 'later_amount'), 'amount_invalid', 'both amounts are needed');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"earning_window": "2 years"}')), 'value_invalid', '12 months or the whole plan');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"basis": "flat_per_job", "flat_amount": "10"}')), 'value_invalid', 'who signed up goes with this kind of rule only');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"who_earns": "job_team"}')), 'value_invalid', 'and the other way round');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule()), 'ok', 'the Owner makes the rule');
select id as rule from public.incentive_rules where tenant_id = :tenant_a and basis = 'plan_orders' \gset
select is((select concat_ws(' ', who_earns, first_amount, later_amount, earning_window) from public.incentive_rules where id = :'rule'), 'plan_signer 50.00 20.00 12_months', 'with 12 months when nothing is chosen');
select is(pg_temp.read_as(:a_owner, format('select public.earnings_rule(%L)', :'rule')) ->> 'later_amount', '20.00', 'the editor gets the amounts');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_id', :'rule', 'earning_window', 'plan', 'later_amount', '25'))), 'ok', 'an unused rule can change');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_id', :'rule'))), 'ok', 'and back');
select ok(not (pg_temp.read_as(:a_owner, 'select public.incentive_calculator_options()')::text like '%' || :'rule' || '%'), 'the calculator, which is about a month of own orders, leaves it out');

-- ======================================================================= 2. first and later orders
select pg_temp.confirmed() as p1 \gset
select is(pg_temp.done_n(:'p1', 1), 'Reception 50 pending_approval', 'the first order: 50 for who signed the customer up');
select is(pg_temp.done_n(:'p1', 2), 'Reception 20 pending_approval', 'the second: 20');
select is(pg_temp.done_n(:'p1', 3), 'Reception 20 pending_approval', 'the third: 20');
select is((select concat_ws(' ', calc ->> 'place', calc ->> 'basis', line_kind) from public.incentive_lines where job_id = pg_temp.order_of(:'p1', 2)), 'later plan_orders earning', 'the line says which it was');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_id', :'rule', 'later_amount', '30'))), 'rule_used', 'a used rule keeps its amounts');
select throws_ok(format('update public.incentive_rules set later_amount = 30 where id = %L', :'rule'), '42501', null, 'in the table too');
select is(pg_temp.done(pg_temp.order_of(:'p1', 4), clock_timestamp() - interval '3 days'), 'Reception 20 pending_approval', 'an order finished before them but entered late is not the first again');
-- Nothing of the team, and nothing for an order that came from no plan.
select is((select count(*)::int from public.incentive_lines l join public.jobs j on j.id = l.job_id where l.rule_id = :'rule' and j.recurring_plan_id is null), 0, 'orders without a plan earn nothing from it');
-- The first one is cancelled afterwards: its 50 goes, and the next one to finish is the first.
create function pg_temp.reopen(p_job uuid) returns void language sql as $$
  update public.jobs j set completed_at = null, completed_by = null,
    stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'new' order by s.sort_order limit 1) where j.id = p_job $$;
select pg_temp.reopen(pg_temp.order_of(:'p1', 1));
select is(pg_temp.pays(pg_temp.order_of(:'p1', 1)), '-', 'reopened: nothing for it');
select is(pg_temp.pays(pg_temp.order_of(:'p1', 2)), 'Reception 20 pending_approval', 'the others keep what they have');
select is(pg_temp.done_n(:'p1', 5), 'Reception 50 pending_approval', 'the next one to finish is the first');
select is(pg_temp.done_n(:'p1', 1), 'Reception 20 pending_approval', 'and the reopened one is then a later one: 50 once for a plan');
-- An order somebody looks at again keeps its place.
select app.incentive_recalc_job(pg_temp.order_of(:'p1', 5), 'Looked at again');
select is(pg_temp.pays(pg_temp.order_of(:'p1', 5)), 'Reception 50 pending_approval', 'worked out again: the same');
-- Rejected by a person: decided, and the next order is not the first because of it.
select pg_temp.confirmed(jsonb_build_object('customer_id', :cust2, 'address_id', 'd7100000-0000-4000-8000-000000000002')) as p2 \gset
select is(pg_temp.done_n(:'p2', 1), 'Reception 50 pending_approval', 'another customer, another plan: its own first order');
select is(pg_temp.etry(:a_owner, 'reject_lines', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.incentive_lines where job_id = pg_temp.order_of(:'p2', 1)), 'reason', 'Not agreed')), 'ok', 'an approver rejects it');
select is(pg_temp.done_n(:'p2', 2), 'Reception 20 pending_approval', 'the next one is a later one');
-- A paid line is corrected like any other.
select is(pg_temp.etry(:a_owner, 'approve_lines', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.incentive_lines where job_id = pg_temp.order_of(:'p2', 2)))), 'ok', 'approved');
select is(pg_temp.etry(:a_owner, 'settle_lines', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.incentive_lines where job_id = pg_temp.order_of(:'p2', 2)), 'expected_total', 20)), 'ok', 'and paid');
select pg_temp.reopen(pg_temp.order_of(:'p2', 2));
select is(pg_temp.pays(pg_temp.order_of(:'p2', 2)), 'Reception 20 settled, Reception -20 pending_approval', 'not finished after all: taken back from the next payment');

-- Finished, then completed again: the first amount is paid once for the plan.
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan paid once')) as q1 \gset
select pg_temp.done_n(:'q1', 1);
select is(pg_temp.etry(:a_owner, 'approve_lines', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.incentive_lines where job_id = pg_temp.order_of(:'q1', 1)))), 'ok', 'the first one is approved');
select is(pg_temp.etry(:a_owner, 'settle_lines', jsonb_build_object('line_ids', (select jsonb_agg(id) from public.incentive_lines where job_id = pg_temp.order_of(:'q1', 1)))), 'ok', 'and paid');
select pg_temp.reopen(pg_temp.order_of(:'q1', 1));
select is(pg_temp.done_n(:'q1', 2), 'Reception 50 pending_approval', 'the first was not done after all: the next one is the first');
select is(pg_temp.done_n(:'q1', 1), 'Reception 50 settled, Reception -30 pending_approval', 'then it is done: a later one, so 30 of the 50 paid is taken back');
select is((select sum(app.incentive_to_pay(l)) from public.incentive_lines l join public.jobs j on j.id = l.job_id where j.recurring_plan_id = :'q1' and l.status <> 'rejected'), 70.00, '50 once and 20 for the two together');
-- The one that finished first is worked out last: one first all the same.
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan the other way round')) as q2 \gset
select is(pg_temp.done_n(:'q2', 2), 'Reception 50 pending_approval', 'worked out first: the first');
select is(pg_temp.done(pg_temp.order_of(:'q2', 1), clock_timestamp() - interval '1 hour'), 'Reception 20 pending_approval', 'finished before it, worked out after it: a later one');
-- Only the first one pays (50 and 0): when it is taken back, the next one to finish still gets it.
update public.incentive_rules set is_active = false where id = :'rule';
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule('{"rule_name": "First only", "first_amount": "50", "later_amount": "0"}')), 'ok', 'an amount for the first job only');
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan first only')) as q3 \gset
select is(pg_temp.done_n(:'q3', 1), 'Reception 50 pending_approval', 'the first pays');
select is(pg_temp.done_n(:'q3', 2), '-', 'the later one does not');
select pg_temp.reopen(pg_temp.order_of(:'q3', 1));
select is(pg_temp.done_n(:'q3', 3), 'Reception 50 pending_approval', 'the first was not done after all: the next to finish gets it, not lost to the one without an amount');
update public.incentive_rules set is_active = false where rule_name = 'First only';
update public.incentive_rules set is_active = true where id = :'rule';
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Test over', next_on = null, due_on = null where id in (:'q1', :'q2', :'q3');

-- Two rules at once: a new amount is a new rule from a date; the place counts for the plan, not the rule.
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_id', :'rule', 'active_to', app.tenant_today(:tenant_a)))), 'ok', 'the old amounts end today');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_name', 'New amounts', 'first_amount', '70', 'later_amount', '30', 'active_from', app.tenant_today(:tenant_a) + 1))), 'ok', 'the new ones begin tomorrow');
select id as rule2 from public.incentive_rules where rule_name = 'New amounts' \gset
select is(pg_temp.done(pg_temp.order_of(:'p1', 6), now() + interval '1 day'), 'Reception 30 pending_approval', 'the sixth order of a running plan: the later amount of the new rule');
update public.incentive_rules set is_active = false where id = :'rule2';
update public.incentive_rules set active_to = null where id = :'rule';

-- ================================================================ 3. the end of the plan, 12 months
-- A plan that began 13 months ago, and one whose end was moved forward after an order was made.
update public.tenant_settings set recurring_max_months = 24 where tenant_id = :tenant_a;
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Long plan', 'ends_on', (:'fifth'::date + interval '20 months')::date)) as p3 \gset
select is(pg_temp.done_n(:'p3', 12), 'Reception 50 pending_approval', 'the last date inside 12 months');
select is(pg_temp.done_n(:'p3', 13), '-', 'the same day a year later is outside');
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_name', 'Whole plan', 'earning_window', 'plan', 'first_amount', '7', 'later_amount', '3'))), 'ok', 'a rule for the whole plan');
select id as rule3 from public.incentive_rules where rule_name = 'Whole plan' \gset
select is(pg_temp.done_n(:'p3', 14), 'Reception 3 pending_approval', 'pays after 12 months too, and the place counts for the plan');
update public.incentive_rules set is_active = false where id = :'rule3';
select pg_temp.order_of(:'p3', 11) as late, pg_temp.order_of(:'p3', 12) as twelfth \gset
update public.recurring_plans set ends_on = (:'fifth'::date + interval '9 months')::date where id = :'p3';
select is(pg_temp.done(:'late'), '-', 'an order for a date after the plan''s end earns nothing');
select is(pg_temp.pays(:'twelfth'), 'Reception 50 pending_approval', 'what was made before the end moved stays');
select app.incentive_recalc_job(:'twelfth', 'Looked at again');
select is(pg_temp.pays(:'twelfth'), 'Reception 50 pending_approval', 'also when it is worked out again');

-- A date moved past the end of the plan, and one moved inside it.
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan with moved dates')) as q4 \gset
select ends_on as q4_end from public.recurring_plans where id = :'q4' \gset
select pg_temp.order_of(:'q4', 1) as moved_in, pg_temp.order_of(:'q4', 2) as moved_out \gset
insert into public.recurring_plan_dates (tenant_id, plan_id, original_on, state, new_on, reason, changed_by)
select :tenant_a, :'q4', j.recurring_for_on, 'moved', case when j.id = :'moved_out' then :'q4_end'::date + 5 else :'q4_end'::date end, 'Asked for another day', :a_owner
from public.jobs j where j.id in (:'moved_in', :'moved_out');
select is(pg_temp.done(:'moved_in'), 'Reception 50 pending_approval', 'moved to its last day: paid');
select is(pg_temp.done(:'moved_out'), '-', 'moved to a day after the plan ends: nothing');
-- Cancelled: what was already made and is still done is paid.
select pg_temp.order_of(:'q4', 3) as still_done \gset
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Moved away', next_on = null, due_on = null where id = :'q4';
select is(pg_temp.done(:'still_done'), 'Reception 20 pending_approval', 'an order made before the plan was cancelled, still done: paid');

-- ========================================================================== 4. the signer left
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan of somebody who leaves')) as p4 \gset
select is(pg_temp.done_n(:'p4', 1), 'Reception 50 pending_approval', 'while they work here');
select pg_temp.order_of(:'p4', 2) as before_leaving \gset
select is(pg_temp.etry(:a_owner, 'continue_plan', jsonb_build_object('plan_id', :'p4', 'pay_to_staff_id', :a_manager, 'ends_on', app.tenant_today(:tenant_a), 'reason', 'x')), 'signer_here', 'nothing to decide while they work here');
select is(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()'), '[]'::jsonb, 'and nothing in the list');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('needs_text', 'Plan not confirmed yet'))), 'saved', 'one plan still waits for the customer''s yes');
select pg_temp.last_id() as waiting \gset
delete from public.notifications where event_key = 'earnings.signer_left';
update public.staff_profiles set status = 'disabled', disabled_at = now() - interval '1 hour' where id = :a_reception;
select is((select string_agg(sp.full_name || ' ' || (n.params ->> 'staff_name') || ' ' || (n.params ->> 'count') || ' ' || n.link_path, ', ') from public.notifications n join public.staff_profiles sp on sp.id = n.recipient_staff_id where n.event_key = 'earnings.signer_left'),
  'Owner Reception 4 /earnings/rules', 'the Super Admin is told once, with the number of recurring orders');
select is(pg_temp.done(pg_temp.order_of(:'p4', 3), now() - interval '30 minutes'), '-', 'finished after they left: nothing');
select is(pg_temp.done(:'before_leaving', (select disabled_at - interval '1 hour' from public.staff_profiles where id = :a_reception)), 'Reception 20 pending_approval', 'finished before they left: theirs');
select app.incentive_recalc_job(pg_temp.order_of(:'p4', 1), 'Looked at again');
select is(pg_temp.pays(pg_temp.order_of(:'p4', 1)), 'Reception 50 pending_approval', 'what they earned stays');

select is(jsonb_array_length(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()')), 4, 'the four running plans are in the Super Admin''s list');
select is(pg_temp.read_as(:a_manager, 'select public.earnings_leavers()'), null, 'a manager gets no list');
-- A customer who confirms after the signer left: the Super Admin is told then.
delete from public.notifications where event_key = 'earnings.signer_left';
select is(pg_temp.act(:a_manager, 'call', jsonb_build_object('plan_id', :'waiting', 'outcome', 'confirmed')), 'saved', 'the customer says yes after the signer left');
select is((select string_agg(sp.full_name || ' ' || (n.params ->> 'staff_name') || ' ' || (n.params ->> 'count'), ', ') from public.notifications n join public.staff_profiles sp on sp.id = n.recipient_staff_id where n.event_key = 'earnings.signer_left'),
  'Owner Reception 1', 'told about that one');
select is(jsonb_array_length(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()')), 5, 'and it is in the list now');
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Test over', next_on = null, due_on = null where id = :'waiting';
select is((select string_agg(x ->> 'name', ', ') from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()') -> 0 -> 'people') x where x ->> 'name' = 'Reception'), null, 'who left is not among the people who work there');
create function pg_temp.go(p_user uuid, p_plan uuid, p_more jsonb default '{}') returns text language sql as $$
  select pg_temp.etry(p_user, 'continue_plan', jsonb_build_object('plan_id', p_plan, 'pay_to_staff_id', 'd1c00000-0000-4000-8000-000000000002', 'ends_on', (select ends_on from public.recurring_plans where id = p_plan), 'reason', 'Looks after the customer now') || p_more) $$;
select is(pg_temp.go(:a_manager, :'p4'), 'not_allowed', 'a manager cannot let it go on');
select is(pg_temp.go(:a_owner, :'p4', '{"reason": " "}'), 'reason_required', 'a reason always');
select is(pg_temp.go(:a_owner, :'p4', jsonb_build_object('ends_on', (select ends_on + 1 from public.recurring_plans where id = :'p4'))), 'end_date_invalid', 'never past the end of the plan');
select is(pg_temp.go(:a_owner, :'p4', jsonb_build_object('ends_on', app.tenant_today(:tenant_a) - 1)), 'end_date_invalid', 'not a day that is over');
select is(pg_temp.go(:a_owner, :'p4', '{"ends_on": null}'), 'end_date_invalid', 'an end date always');
select is(pg_temp.go(:a_owner, :'p4', jsonb_build_object('pay_to_staff_id', :b_owner)), 'staff_invalid', 'nobody of another company');
select is(pg_temp.go(:b_owner, :'p4'), 'not_found', 'and no plan of another company');
update public.staff_branches set is_active = false where staff_id = :a_field2 and branch_id = :a_branch_parent;
select is(pg_temp.go(:a_owner, :'p4', jsonb_build_object('pay_to_staff_id', :a_field2)), 'staff_invalid', 'nobody who works at other locations only');
select (:'fifth'::date + interval '4 months')::date as until \gset
select is(pg_temp.go(:a_owner, :'p4', jsonb_build_object('ends_on', :'until')), 'ok', 'the Super Admin lets it go on for the manager');
select is(pg_temp.go(:a_owner, :'p4'), 'already_continued', 'once for a plan');
select is(pg_temp.pays(pg_temp.order_of(:'p4', 3)), '-', 'orders finished before the decision stay without');
select app.incentive_recalc_job(pg_temp.order_of(:'p4', 3), 'Looked at again');
select is(pg_temp.pays(pg_temp.order_of(:'p4', 3)), '-', 'also when they are worked out again');
select is(pg_temp.done_n(:'p4', 4), 'Manager 20 pending_approval', 'the next one is for the manager, as a later one');
select is(pg_temp.done_n(:'p4', 5), 'Manager 20 pending_approval', 'the last date inside the decision');
select is(pg_temp.done_n(:'p4', 6), '-', 'after the date of the decision: nothing');
select is((select concat_ws(' | ', x -> 'continued' ->> 'name', x -> 'continued' ->> 'ends_on', x -> 'continued' ->> 'reason') from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()')) x where x ->> 'plan_id' = :'p4'),
  'Manager | ' || :'until' || ' | Looks after the customer now', 'the list shows what was decided');
select is((select string_agg(action, ',') from public.activity_log where record_id = (select id from public.recurring_incentive_overrides where plan_id = :'p4')), 'earnings.leaver_override.created', 'and it is in the activity log');
select throws_ok(format('update public.recurring_incentive_overrides set ends_on = current_date where plan_id = %L', :'p4'), '42501', null, 'never changed');
-- It can also go on for the person who left.
select is(pg_temp.go(:a_owner, :'p1', jsonb_build_object('pay_to_staff_id', :a_reception, 'reason', 'As agreed')), 'ok', 'for the person who left');
select is(pg_temp.done_n(:'p1', 7), 'Reception 20 pending_approval', 'then they still earn');
-- Whoever was named leaves too: it stops.
select pg_temp.go(:a_owner, :'p2') as p2_go \gset
select is(:'p2_go'::text, 'ok', 'the manager for another one');
update public.staff_profiles set status = 'disabled', disabled_at = clock_timestamp() where id = :a_manager;
select is(pg_temp.done_n(:'p2', 3), '-', 'the named person left as well');
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_manager;
-- They come back: from then on they earn again where nobody else was named.
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_reception;
select is(pg_temp.done(pg_temp.order_of(:'p3', 2)), 'Reception 20 pending_approval', 'back at work');
-- An ended plan.
update public.staff_profiles set status = 'disabled', disabled_at = clock_timestamp() where id = :a_reception;
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Moved away', next_on = null, due_on = null where id = :'p3';
select is(pg_temp.go(:a_owner, :'p3'), 'plan_ended', 'an ended plan has nothing to go on');
select is((select count(*)::int from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_leavers()')) x where x ->> 'plan_id' = :'p3'), 0, 'and is not in the list');

-- ============================================================================== 5. roles, preview
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_reception;
select pg_temp.confirmed(jsonb_build_object('needs_text', 'Plan for the roles')) as p5 \gset
select is(pg_temp.etry(:a_owner, 'save_rule', pg_temp.rule(jsonb_build_object('rule_name', 'Managers only', 'first_amount', '9', 'later_amount', '9', 'is_all_roles', false, 'role_ids', (select jsonb_agg(role_id) from public.staff_profiles where id = :a_manager)))), 'ok', 'a rule for some roles');
select is(pg_temp.done_n(:'p5', 1), 'Reception 50 pending_approval', 'pays the signer only when their role is in it');
select job_number as nr from public.jobs where id = pg_temp.order_of(:'p5', 1) \gset
select is((select concat_ws(' ', x ->> 'applies', x #>> '{lines,0,label}', x #>> '{lines,0,amount}', x #>> '{lines,0,place}') from pg_temp.read_as(:a_owner, format('select public.earnings_preview(%L, %L)', pg_temp.rule('{"rule_name": "Try", "first_amount": "80"}'), :'nr')) x), 'true Reception 80.00 first', 'the preview shows what an order would give');
select id as plain_id, job_number as plain from public.jobs where tenant_id = :tenant_a and recurring_plan_id is null and cancelled_at is null and not is_pending_lead
  and workspace_id = (pg_temp.form() ->> 'workspace_id')::uuid order by job_number limit 1 \gset
select pg_temp.done(:'plain_id');
select is(pg_temp.read_as(:a_owner, format('select public.earnings_preview(%L, %L)', pg_temp.rule(), :'plain')) ->> 'reason', 'not_recurring', 'an order that came from no plan: said so');
select throws_like(format('select pg_temp.read_as(%L, %L)', :a_owner, format('select public.earnings_preview(%L, null, ''100'')', pg_temp.rule())), '%order that came from a recurring order%', 'an amount alone cannot show it');

select is((select string_agg(distinct l ->> 'place', ',' order by l ->> 'place') from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.earnings_lines()') -> 'lines') l where l ->> 'basis' = 'plan_orders'), 'first,later', 'the list of lines says which of the two amounts a line is');

select * from finish();
rollback;
