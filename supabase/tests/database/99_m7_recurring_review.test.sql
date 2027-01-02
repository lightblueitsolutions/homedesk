-- M7, recurring orders: what the fresh review found. A moved date after a new schedule, the last date
-- of a plan, companies without the Leads part, customers who are removed or must not be contacted,
-- a run that stops halfway, and what is written down for whom.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql
select no_plan();
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Not in this test', due_on = null, next_on = null where ended_at is null;
update public.follow_up_items set status = 'cancelled', done_at = now(), done_by = created_by where status = 'open';
delete from app.recurring_runs;

create function pg_temp.run(p_day date, p_most interval default '1 minute') returns integer language sql as $$
  select app.run_recurring_orders((p_day::text || ' 09:00')::timestamp at time zone 'Asia/Kolkata', p_most) $$;
create function pg_temp.orders(p_plan uuid) returns text language sql as $$
  select coalesce(string_agg(to_char(j.recurring_for_on, 'DD') || case when j.requested_on <> j.recurring_for_on then '>' || to_char(j.requested_on, 'DD') else '' end, ' ' order by j.recurring_for_on), '-')
  from public.jobs j where j.recurring_plan_id = p_plan $$;
create function pg_temp.open_items(p_plan uuid) returns text language sql as $$
  select coalesce(string_agg(f.kind, ' ' order by f.kind), '-') from public.follow_up_items f where f.recurring_plan_id = p_plan and f.status = 'open' $$;
create function pg_temp.read(p_user uuid, p_sql text, p_ai boolean default false) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  if p_ai then
    update app_auth.sessions set is_ai_connector = true where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  end if;
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into v;
  reset role;
  if p_ai then
    update app_auth.sessions set is_ai_connector = false where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  end if;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
create function pg_temp.lead(p_user uuid, p_action text, p jsonb) returns text language plpgsql as $$
declare v_hint text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform public.keyed_action('leads_action', v_session, '198.51.100.73', p_action, p || jsonb_build_object('request_key', gen_random_uuid()), gen_random_uuid()::text);
  perform set_config('request.jwt.claims', '', true);
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.module(p_key text, p_on boolean) returns void language sql as $$
  insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values ('d1000000-0000-4000-8000-000000000000', p_key, case when p_on then 'on' else 'off' end, 'Test')
  on conflict (tenant_id, module_key) do update set override_state = excluded.override_state $$;

-- ================================================================== moved, then a new schedule
select pg_temp.confirmed('{"repeat_unit": "day", "repeat_every": 1, "days_ahead": 0}') as p1 \gset
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'new_on', :'fifth'::date + 8, 'reason', 'Away')), 'saved', 'the 5th is moved to the 13th');
select is(pg_temp.act(:a_reception, 'edit', pg_temp.form('{"repeat_unit": "day", "repeat_every": 1, "days_ahead": 0}') || jsonb_build_object('plan_id', :'p1', 'edits', 0,
  'first_on', :'fifth'::date + 7, 'ends_on', :'fifth'::date + 9, 'reason', 'Starts later')), 'saved', 'then the plan starts on the 12th');
select is((select sum(pg_temp.run(:'fifth'::date + d))::int from generate_series(6, 9) d), 4, 'four orders');
select is(pg_temp.orders(:'p1'), '05>13 12 13 14', 'the moved one among them, and none is lost');

-- The end moved in front of a moved date: still made.
select pg_temp.confirmed('{"repeat_unit": "day", "repeat_every": 1, "days_ahead": 0}') as p2 \gset
select pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p2', 'original_on', :'fifth'::date + 4, 'new_on', :'fifth'::date + 6, 'reason', 'Away'));
select is(pg_temp.act(:a_reception, 'edit', pg_temp.form('{"repeat_unit": "day", "repeat_every": 1, "days_ahead": 0}') || jsonb_build_object('plan_id', :'p2', 'edits', 0,
  'first_on', :'fifth', 'ends_on', :'fifth'::date + 1, 'reason', 'Ends early')), 'saved', 'the plan ends on the 6th');
select is((select sum(pg_temp.run(:'fifth'::date + d))::int from generate_series(0, 7) d), 3, 'its two dates and the moved one');
select is(pg_temp.orders(:'p2'), '05 06 09>11', 'as promised');
select is((select status from public.recurring_plans where id = :'p2'), 'expired', 'then it ends');

-- ================================================================ the last date is the one missed
select pg_temp.confirmed(jsonb_build_object('days_ahead', 0, 'ends_on', :'fifth')) as p3 \gset
select is(pg_temp.run(:'fifth'::date + 3), 0, 'the run stood still over the only date');
select is(pg_temp.plan_says(:'p3') || ' / ' || pg_temp.open_items(:'p3'), 'expired next - / plan_expired_message recurring_problem', 'the desk has the task although the plan has ended');
select id as task from public.follow_up_items where recurring_plan_id = :'p3' and kind = 'recurring_problem' \gset
select is(pg_temp.act(:a_reception, 'item_done', jsonb_build_object('item_id', :'task', 'outcome', 'done')), 'saved', 'and can say that it looked at it');

-- A date that was not made stays a task when the plan is paused and resumed; the reason of a pause does not.
select pg_temp.confirmed('{"days_ahead": 0}') as p4 \gset
select pg_temp.run(:'fifth'::date + 4);
select pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'p4', 'reason', 'On holiday'));
select pg_temp.act(:a_reception, 'resume', jsonb_build_object('plan_id', :'p4', 'reason', 'Back again'));
select is(pg_temp.open_items(:'p4'), 'recurring_problem', 'resuming does not answer for a date that was not made');
select pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'p4', 'reason', 'Test over'));

-- ============================================================== the last reminder, called too late
select pg_temp.confirmed(jsonb_build_object('plan_type', 'reminder', 'days_ahead', 0, 'ends_on', :'fifth')) as r1 \gset
select pg_temp.confirmed(jsonb_build_object('plan_type', 'reminder', 'days_ahead', 0, 'ends_on', :'fifth')) as r2 \gset
select pg_temp.run(:'fifth'), pg_temp.run(:'fifth'::date + 1);
select is(pg_temp.plan_says(:'r1') || ' / ' || pg_temp.open_items(:'r1'), 'expired next - / plan_expired_message reminder_plan_call', 'the plan has ended, its last call is open');
select id as c1 from public.follow_up_items where recurring_plan_id = :'r1' and kind = 'reminder_plan_call' \gset
select id as c2 from public.follow_up_items where recurring_plan_id = :'r2' and kind = 'reminder_plan_call' \gset
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('item_id', :'c1', 'outcome', 'confirmed')), 'saved', 'it is answered all the same');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('item_id', :'c2', 'outcome', o)), 'saved', 'nobody answers: ' || o) from unnest(array['no_answer', 'not_reachable']) o;
select is(pg_temp.open_items(:'r2'), 'plan_expired_message reminder_plan_call', 'after two tries it is still to be made');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('item_id', :'c2', 'outcome', 'no_answer')), 'saved', 'the third');
select is((select f.status || ' ' || p.status from public.follow_up_items f join public.recurring_plans p on p.id = f.recurring_plan_id where f.id = :'c2'), 'cancelled expired', 'gives it up; the plan stays as it was');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'r1', 'outcome', 'confirmed')), 'plan_ended', 'without a call on the list an ended plan takes none');

-- ================================================================= a company without the Leads part
select pg_temp.confirmed(jsonb_build_object('plan_type', 'reminder', 'days_ahead', 0)) as r3 \gset
select pg_temp.run(:'fifth');
select id as c3 from public.follow_up_items where recurring_plan_id = :'r3' and kind = 'reminder_plan_call' \gset
select pg_temp.act(:a_reception, 'create', pg_temp.form('{"customer_id": "d7000000-0000-4000-8000-000000000002", "address_id": "d7100000-0000-4000-8000-000000000002"}'));
select pg_temp.last_id() as n1 \gset
select pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'n1', 'outcome', 'declined', 'declined_reason', 'other', 'reason', 'My sister is ill', 'call_back_on', :'today'::date + 40));
select id as b1 from public.follow_up_items where recurring_plan_id = :'n1' and kind = 'declined_recurring_callback' \gset
set local session_replication_role = replica;
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by)
select 'd7f30000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, r.workspace_id, 'PD-977002', r.customer_id, 'phone', :'today', 'Typed', s.id, :a_reception, :a_reception
from public.recurring_plans r join public.workspace_stages s on s.workspace_id = r.workspace_id and s.tag = 'new' where r.id = :'r3' limit 1;
set local session_replication_role = origin;
select pg_temp.module('leads', false);
select is(app.module_on(:tenant_a, 'leads'), false, 'Leads are switched off');
select is(pg_temp.lead(:a_reception, 'convert_item', jsonb_build_object('item_id', :'c3', 'job_id', 'd7f30000-0000-4000-8000-000000000002')), 'saved', '"Yes, make the order now" is written down');
select is(pg_temp.lead(:a_reception, 'item_call', jsonb_build_object('item_id', :'b1', 'outcome', 'no_answer')), 'saved', 'and so is the call-back of a customer who said no');
select pg_temp.login_as(:a_reception);
select throws_ok(format('insert into public.lead_calls (tenant_id, branch_id, outcome, request_key, created_by) values (%L, %L, ''no_answer'', gen_random_uuid(), %L)', :tenant_a, :a_branch_parent, :a_reception),
  '42501', null, 'no other call is');
select set_config('request.jwt.claims', '', true);
select pg_temp.module('leads', true);

-- With recurring orders switched off their calls are on no list.
update public.follow_up_items set due_at = now() where id = :'b1';
create function pg_temp.listed(p_id uuid) returns bigint language sql as $$
  select count(*) from jsonb_array_elements(pg_temp.read('d1c00000-0000-4000-8000-000000000003', 'public.follow_up_list(''{}'')') -> 'rows') r where r ->> 'id' = p_id::text $$;
select is(pg_temp.listed(:'b1'), 1::bigint, 'the call-back is on the follow-up list');
select pg_temp.module('recurring_orders', false);
select is(pg_temp.listed(:'b1'), 0::bigint, 'not while the company has recurring orders switched off');
select pg_temp.module('recurring_orders', true);
select is(pg_temp.listed(:'b1'), 1::bigint, 'and it is back afterwards');

-- ================================================================================= do not contact
insert into public.flag_types (id, tenant_id, name, stops_contact) values ('d7f00000-0000-4000-8000-000000000003', :tenant_a, 'No calls please', true);
insert into public.customers (id, tenant_id, mobile, name) values
  ('d7000000-0000-4000-8000-000000000003', :tenant_a, '+919700070003', 'Plan customer three'), ('d7000000-0000-4000-8000-000000000004', :tenant_a, '+919700070004', 'Plan customer four');
insert into public.customer_addresses (id, tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code, is_default) values
  ('d7100000-0000-4000-8000-000000000003', :tenant_a, 'd7000000-0000-4000-8000-000000000003', '3 Test Road', 'Kochi', 'IN-KL', 'IN', '682001', true);
\set three '{"customer_id": "d7000000-0000-4000-8000-000000000003", "address_id": "d7100000-0000-4000-8000-000000000003"}'
-- A flag after the no: the call-back goes.
insert into public.customer_flags (id, tenant_id, customer_id, flag_type_id, created_by) values ('d7f40000-0000-4000-8000-000000000001', :tenant_a, :cust2, 'd7f00000-0000-4000-8000-000000000003', :a_owner);
select is(pg_temp.open_items(:'n1'), '-', 'a customer who said no and is then flagged is not called back');
-- A flag that comes with a joined customer.
select pg_temp.act(:a_reception, 'create', pg_temp.form(:'three')); select pg_temp.last_id() as w1 \gset
insert into public.customer_flags (id, tenant_id, customer_id, flag_type_id, created_by) values ('d7f40000-0000-4000-8000-000000000002', :tenant_a, 'd7000000-0000-4000-8000-000000000004', 'd7f00000-0000-4000-8000-000000000003', :a_owner);
select pg_temp.login_as(:a_owner);
select public.merge_customers('d7000000-0000-4000-8000-000000000003', 'd7000000-0000-4000-8000-000000000004', 'Same person') is not null as merged \gset
select set_config('request.jwt.claims', '', true);
select is(pg_temp.plan_says(:'w1') || ' / ' || pg_temp.open_items(:'w1'), 'paused no_contact next - / recurring_problem', 'joining with a flagged customer stops the kept one''s plan too');
-- And a plan that comes to a flagged customer.
update public.customer_flags set removed_at = now(), removed_by = :a_owner, remove_reason = 'Asked again' where customer_id in (:cust2, 'd7000000-0000-4000-8000-000000000003') and removed_at is null;
insert into public.customers (id, tenant_id, mobile, name) values ('d7000000-0000-4000-8000-000000000005', :tenant_a, '+919700070005', 'Plan customer five');
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, 'd7000000-0000-4000-8000-000000000005', 'd7f00000-0000-4000-8000-000000000003', :a_owner);
select pg_temp.act(:a_reception, 'create', pg_temp.form('{"customer_id": "d7000000-0000-4000-8000-000000000002", "address_id": "d7100000-0000-4000-8000-000000000002"}'));
select pg_temp.last_id() as w2 \gset
select pg_temp.login_as(:a_owner);
select public.merge_customers('d7000000-0000-4000-8000-000000000005', :cust2, 'Same person') is not null as merged \gset
select set_config('request.jwt.claims', '', true);
select is(pg_temp.plan_says(:'w2') || ' / ' || pg_temp.open_items(:'w2'), 'paused no_contact next - / recurring_problem', 'a plan that moves to a flagged customer stops as well');
-- Nobody is told to offer more to such a customer.
update public.recurring_plans set confirmed_at = now() where id = :'w2';
select ends_on as w2_end from public.recurring_plans where id = :'w2' \gset
select app.recurring_point(:'w2', null) is not null as pointed \gset
select pg_temp.run(:'w2_end'::date - 5);
select is(pg_temp.open_items(:'w2'), 'recurring_problem', 'five days before the end nobody is asked to offer more');

-- ============================================================================ ends soon, answered
select pg_temp.confirmed(jsonb_build_object('ends_on', :'fifth'::date + 40)) as e1 \gset
select pg_temp.run(:'fifth'::date + 35);
select ok(pg_temp.open_items(:'e1') like 'plan_expiry_reminder%', 'the end is near');
select is(pg_temp.act(:a_reception, 'edit', pg_temp.form(jsonb_build_object('ends_on', :'fifth'::date + 150)) || jsonb_build_object('plan_id', :'e1', 'edits', 0, 'reason', 'Goes on')), 'saved', 'the customer goes on');
select ok(pg_temp.open_items(:'e1') not like '%plan_expiry_reminder%', 'which answers the task');

-- ============================================================================ a run stopped halfway
update public.recurring_plans set due_on = null where tenant_id = :tenant_a and ended_at is null;
delete from public.notifications where event_key = 'jobs.recurring_made';
update app.recurring_runs set after_plan = :'e1', tally = jsonb_build_object('made:' || :a_branch_parent, 2) where tenant_id = :tenant_a;
select is(pg_temp.run(:'fifth'::date + 36), 0, 'the time ran out after the last plan; the next run finds nothing more to make');
select is((select string_agg(distinct params ->> 'count', ',') from public.notifications where event_key = 'jobs.recurring_made' and record_id = :a_branch_parent), '2', 'and still tells the desk about the two orders');
select is((select after_plan::text || tally::text from app.recurring_runs where tenant_id = :tenant_a), null, 'then the round is closed');

-- ================================================================================= who earns, once
select id as made from public.jobs where recurring_plan_id = :'p2' order by recurring_for_on limit 1 \gset
select 'd7f30000-0000-4000-8000-000000000002' as typed \gset
select is((select jsonb_agg(r.order_kind) from public.workspace_upload_rules r, public.jobs j where j.id = :'made' and r.id = (app.order_upload_rule(j)).id), '["recurring"]'::jsonb, 'an order made by a plan follows the photo rule for recurring orders');
select is((select jsonb_agg(r.order_kind) from public.workspace_upload_rules r, public.jobs j where j.id = :'typed' and r.id = (app.order_upload_rule(j)).id), '["one_off"]'::jsonb, 'a typed one the usual rule');
insert into public.incentive_rules (id, tenant_id, rule_name, workspace_ids, who_earns, basis, flat_amount, active_from, created_by)
values ('d7f50000-0000-4000-8000-000000000001', :tenant_a, 'First entry test', array[:'ws'::uuid], 'first_entry', 'flat_per_job', 20, :'today'::date - 1, :a_owner);
update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed' limit 1), stage_changed_at = now(), completed_at = now(), completed_by = :a_manager
where j.id in (:'made', :'typed');
select is((select count(*)::int from public.incentive_lines where job_id = :'typed' and rule_id = 'd7f50000-0000-4000-8000-000000000001'), 1, 'a finished typed order pays whoever took it');
select is((select count(*)::int from public.incentive_lines where job_id = :'made'), 0, 'a finished order of a plan pays nobody for the entry');

-- ================================================================= an assistant, and the form
select isnt(pg_temp.read(:a_reception, 'public.recurring_plan_page(' || quote_literal(:'e1') || ')'), null, 'the front desk reads the plan');
select is(pg_temp.read(:a_reception, x, true), null, 'an AI session does not: ' || split_part(x, '(', 1))
from unnest(array['public.recurring_plan_page(' || quote_literal(:'e1') || ')', 'public.recurring_list(''{}'')', 'public.recurring_calls(''{}'')', 'public.recurring_form(jsonb_build_object(''plan_id'', ' || quote_literal(:'e1') || '))']) x;
insert into public.customer_people (id, tenant_id, customer_id, name) values ('d7f60000-0000-4000-8000-000000000001', :tenant_a, :cust, 'A relative'), ('d7f60000-0000-4000-8000-000000000002', :tenant_a, :cust, 'Another');
select is(pg_temp.act(:a_reception, 'edit', pg_temp.form(jsonb_build_object('ends_on', :'fifth'::date + 150, 'person_id', 'd7f60000-0000-4000-8000-000000000001')) || jsonb_build_object('plan_id', :'e1', 'edits', 1, 'reason', 'For a relative')), 'saved', 'the plan is for a relative');
update public.customer_people set is_active = false where customer_id = :cust;
select is((select jsonb_agg(x ->> 'name') from jsonb_array_elements(pg_temp.read(:a_reception, 'public.recurring_form(jsonb_build_object(''plan_id'', ' || quote_literal(:'e1') || '))') -> 'people') x), '["A relative"]'::jsonb, 'who stays on offer when taken off the customer''s list');

-- ================================================================== what is written about a customer
select pg_temp.act(:a_reception, 'create', pg_temp.form()); select pg_temp.last_id() as g1 \gset
select pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'e1', 'original_on', (:'fifth'::date + interval '2 months')::date, 'reason', 'Private words one'));
select pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'g1', 'outcome', 'declined', 'declined_reason', 'other', 'reason', 'Private words two'));
select is((select count(*)::int from public.recurring_plan_changes where plan_id = :'g1' and to_jsonb(recurring_plan_changes)::text like '%Private words%'), 0, 'the history does not repeat why the customer said no');
select ok(pg_temp.read(:a_reception, 'public.recurring_plan_page(' || quote_literal(:'g1') || ')')::text like '%Private words two%', 'the plan and its call show it');
select pg_temp.end_open_work(:cust);
select pg_temp.login_as(:a_owner);
select public.anonymise_customer(:cust, 'Asked for it', 'REMOVE') is not null as gone \gset
select set_config('request.jwt.claims', '', true);
select is(pg_temp.read(:a_owner, 'public.recurring_plan_page(' || quote_literal(p) || ')')::text like '%Private words%', false, 'removed with the customer: ' || n) from (values (:'e1', 'a skipped date'), (:'g1', 'the reason')) x(p, n);
select is((select count(*)::int from public.recurring_plan_dates d where d.reason like '%Private%') + (select count(*)::int from public.recurring_plans r where to_jsonb(r)::text like '%Private%'), 0, 'and cleared where it can be');

select * from finish();
rollback;
