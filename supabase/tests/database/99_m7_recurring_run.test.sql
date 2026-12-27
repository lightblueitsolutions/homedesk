-- M7, recurring orders: the run that makes them. One order for each plan date, in advance, for a day
-- the location is open; never without the customer's yes; after a stop each missed one once; ends.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql
select no_plan();
-- Only the plans of this test.
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Not in this test', due_on = null where ended_at is null;
delete from app.recurring_runs;

-- A moment on a day by the company's own clock.
create function pg_temp.at(p_day date, p_time text default '09:00') returns timestamptz language sql as $$ select (p_day::text || ' ' || p_time)::timestamp at time zone 'Asia/Kolkata' $$;
create function pg_temp.run(p_day date, p_time text default '09:00') returns integer language sql as $$ select app.run_recurring_orders(pg_temp.at(p_day, p_time), '1 minute') $$;
create function pg_temp.orders(p_plan uuid) returns text language sql as $$
  select coalesce(string_agg(to_char(j.recurring_for_on, 'DD') || case when j.requested_on <> j.recurring_for_on then '>' || to_char(j.requested_on, 'DD') else '' end, ' ' order by j.recurring_for_on), '-')
  from public.jobs j where j.recurring_plan_id = p_plan $$;

-- ================================================================================= the main case
select pg_temp.confirmed() as p1 \gset
select is(pg_temp.run(:'fifth'::date - 3, '23:59'), 0, 'one minute before the 3rd: nothing');
select is(pg_temp.run(:'fifth'::date - 2, '00:00'), 1, 'the 3rd begins by the company''s own clock: one order');
select is(pg_temp.orders(:'p1'), '05', 'for the 5th');
select is(pg_temp.run(:'fifth'::date - 2, '00:00'), 0, 'the same run again adds none');
select is(pg_temp.run(:'fifth'::date - 2, '01:00'), 0, 'nor an hour later');
select is(pg_temp.run(:'fifth'::date, '12:00'), 0, 'nor on the day itself');
select is(pg_temp.orders(:'p1'), '05', 'still one');
select is(pg_temp.plan_says(:'p1'), 'active next ' || (:'fifth'::date + interval '1 month')::date, 'the plan looks at the next month');
select * from public.jobs where recurring_plan_id = :'p1' \gset j_
select is(concat_ws(' ', :'j_order_source', :'j_requested_on', :'j_needs_text', :'j_is_pending_lead', :'j_customer_id', :'j_address_id', :'j_branch_id', :'j_is_at_customer_home'),
  concat_ws(' ', 'recurring', :'fifth', 'Ten boxes of the usual', 'f', :cust, :addr, :a_branch_parent, 't'), 'the order says what the plan says');
select is((select s.tag from public.workspace_stages s where s.id = :'j_stage_id'), 'new', 'in the first stage, not waiting with the leads');
select is((select concat_ws(' ', event, reason, coalesce(created_by::text, 'HomeDesk')) from public.job_stage_history where job_id = :'j_id'), 'entered recurring HomeDesk', 'its history begins with how it came');
select is((select first_entry_by from public.jobs where id = :'j_id'), null, 'nobody at the desk took it, so nobody earns for taking it');
select is((select count(*)::int from public.incentive_lines where job_id = :'j_id'), 0, 'no incentive line yet');
select is((select string_agg(distinct params ->> 'count', ',') || ' ' || bool_or(recipient_staff_id = :a_reception)::text from public.notifications where event_key = 'jobs.recurring_made' and record_id = :a_branch_parent), '1 true', 'the front desk sees that one was made');
select is((select app.order_upload_rule(j) from public.jobs j where j.id = :'j_id'), app.order_upload_rule((select j from public.jobs j where j.id = :'j_id')), 'the photo rule is asked for this order');

-- The same columns as an order typed at the desk, except where it came from.
select pg_temp.login_as(:a_reception);
select (public.create_first_entry(jsonb_build_object('mobile', '+919700070001', 'customer_name', 'Plan customer one', 'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:'ws'),
  'address_id', :addr, 'needs_text', 'Ten boxes of the usual', 'order_source', 'phone', 'duplicate_reason', 'Test')) #>> '{jobs,0,id}') as typed \gset
select set_config('request.jwt.claims', '', true);
select is((select string_agg(k, ',' order by k) from (select to_jsonb(j) as j from public.jobs j where id = :'typed') t, (select to_jsonb(j) as j from public.jobs j where id = :'j_id') r, jsonb_object_keys(t.j) k
           where t.j -> k is distinct from r.j -> k),
  'created_by,first_entry_by,id,is_pending_lead,job_number,order_source,recurring_for_on,recurring_plan_id,requested_on,stage_id', 'a typed order differs in these columns only')
where (select is_pending_leads_on from public.workspaces where id = :'ws');
select is((select string_agg(k, ',' order by k) from (select to_jsonb(j) as j from public.jobs j where id = :'typed') t, (select to_jsonb(j) as j from public.jobs j where id = :'j_id') r, jsonb_object_keys(t.j) k
           where t.j -> k is distinct from r.j -> k),
  'created_by,first_entry_by,id,job_number,order_source,recurring_for_on,recurring_plan_id,requested_on', 'a typed order differs in these columns only')
where not (select is_pending_leads_on from public.workspaces where id = :'ws');

-- The value is typed on the order's own bill when it is known; the expected amount never becomes money.
select is((select count(*)::int from public.invoice_rows where job_id = :'j_id'), 0, 'the expected amount is no bill');
create function pg_temp.bill(p_job uuid, p_number text, p_amount text) returns text language plpgsql as $$
declare v_session uuid;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform public.money_action(v_session, '198.51.100.71'::inet, 'add_invoice_row', jsonb_build_object('job_id', p_job, 'invoice_number', p_number, 'amount', p_amount, 'request_key', gen_random_uuid()));
  return 'saved';
end;
$$;
select is(pg_temp.bill(:'j_id', 'REC-1', '475'), 'saved', 'the bill of the first order is typed');
select is((select string_agg(r.amount::text, ',') from public.invoice_rows r where r.job_id = :'j_id'), '475.00', 'with what it really cost');
select is((select expected_amount from public.recurring_plans where id = :'p1'), 450.00::numeric, 'and the plan keeps what is expected');

-- ================================================================================== closed days
select (:'fifth'::date + interval '1 month')::date as sixth \gset
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (:tenant_a, :a_branch_parent, :'sixth', 'Holiday'), (:tenant_a, :a_branch_parent, :'sixth'::date + 1, 'Second day');
select is(pg_temp.run(:'sixth'::date - 2), 1, 'the 5th is a holiday');
select is(pg_temp.orders(:'p1'), '05 05>07', 'the order is for the next open day and keeps its planned date');
select is((select count(distinct coalesce(j.trip_id, j.id))::int || ' ' || (select count(*) from public.invoice_rows r join public.jobs k on k.id = r.job_id where k.recurring_plan_id = :'p1')
           from public.jobs j where j.recurring_plan_id = :'p1'), '2 1', 'the second order has a bill of its own, still without a value');
-- Moved by a person to another day; and one skipped.
select (:'fifth'::date + interval '2 months')::date as seventh \gset
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'seventh', 'new_on', :'seventh'::date + 5, 'reason', 'Away')), 'saved', 'the third one moved by five days');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', (:'seventh'::date + interval '1 month')::date, 'reason', 'Away')), 'saved', 'the fourth skipped');
select is(pg_temp.run(:'seventh'::date - 2), 0, 'nothing two days before the planned date');
select is(pg_temp.run(:'seventh'::date + 3), 1, 'but two days before the new one');
select is(pg_temp.orders(:'p1'), '05 05>07 05>10', 'with both dates');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'seventh', 'reason', 'x')), 'date_made', 'an order that is there is changed as an order');
select is(pg_temp.run((:'seventh'::date + interval '1 month')::date), 0, 'the skipped one is not made');

-- ================================================================================ never too early
select pg_temp.act(:a_reception, 'create', pg_temp.form()); select pg_temp.last_id() as p2 \gset
select is(pg_temp.run(:'fifth'::date, '18:00'), 0, 'a plan the customer has not confirmed makes no order on its date');
select is(pg_temp.plan_says(:'p2'), 'awaiting_confirmation next -', 'it waits');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', o)), 'saved', o) from unnest(array['no_answer', 'not_reachable', 'no_answer']) o;
select is(pg_temp.run(:'fifth'::date, '20:00'), 0, 'nor one that is paused');
select pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', p, 'reason', 'Test over')) from unnest(array[:'p1', :'p2']) p;
select is((select count(*)::int from public.jobs where recurring_plan_id = :'p1' and cancelled_at is null), 3, 'orders that are there stay when the plan is cancelled');

-- ===================================================================== after the run stood still
select pg_temp.confirmed('{"repeat_unit": "day", "repeat_every": 1, "days_ahead": 0}') as p3 \gset
select is(pg_temp.run(:'fifth'::date, '06:00'), 1, 'a daily plan, no days ahead');
select is(pg_temp.run(:'fifth'::date + 1, '06:00'), 1, 'six hours late is still the same day');
select is(pg_temp.run(:'fifth'::date + 1, '06:01'), 0, 'once');
select is(pg_temp.run(:'fifth'::date + 3, '06:00'), 2, 'a day missed: yesterday''s comes today, with today''s');
select is(pg_temp.orders(:'p3'), '05 06 07>08 08', 'yesterday''s keeps its planned date');
select is(pg_temp.run(:'fifth'::date + 7, '06:00'), 2, 'three days missed: only yesterday''s and today''s are made');
select is(pg_temp.orders(:'p3'), '05 06 07>08 08 11>12 12', 'the older two are not made silently');
select is((select string_agg(to_char(original_on, 'DD') || ' ' || missed_why, ', ' order by original_on) from public.recurring_plan_dates where plan_id = :'p3'), '09 late, 10 late', 'the plan says so');
select is((select count(*)::int from public.follow_up_items where recurring_plan_id = :'p3' and kind = 'recurring_problem' and status = 'open' and note = 'late'), 2, 'and each is a task for the desk');
select is((select params ->> 'count' from public.notifications where event_key = 'jobs.recurring_missed' and recipient_staff_id = :a_manager), '2', 'the branch manager is told once');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p3', 'original_on', :'fifth'::date + 4, 'reason', 'Not needed any more')), 'saved', 'the desk says one is not needed');
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p3', 'original_on', :'fifth'::date + 5, 'new_on', :'fifth'::date + 9, 'reason', 'Still wanted')), 'saved', 'and the other is');
select is((select count(*)::int from public.follow_up_items where recurring_plan_id = :'p3' and kind = 'recurring_problem' and status = 'open'), 0, 'both tasks are done');
select is(pg_temp.run(:'fifth'::date + 8, '06:00') + pg_temp.run(:'fifth'::date + 9, '06:00'), 3, 'it comes on its new day');
select ok(pg_temp.orders(:'p3') like '%10>14%', 'with its planned date');

-- Switched off for a while: what passed is not made afterwards.
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_a, 'recurring_orders', 'off', 'Test') on conflict (tenant_id, module_key) do update set override_state = 'off';
select is(pg_temp.run(:'fifth'::date + 10, '06:00') + pg_temp.run(:'fifth'::date + 12, '06:00'), 0, 'switched off for the company: nothing');
update public.tenant_module_overrides set override_state = 'on' where tenant_id = :tenant_a and module_key = 'recurring_orders';
select is(pg_temp.run(:'fifth'::date + 13, '06:00'), 1, 'on again: only today''s');
select is((select count(*)::int from public.recurring_plan_dates where plan_id = :'p3' and missed_why = 'switched_off'), 3, 'the plan shows which dates passed');
select is((select count(*)::int from public.follow_up_items where recurring_plan_id = :'p3' and kind = 'recurring_problem' and status = 'open'), 0, 'without a task for each');
update public.tenant_subscriptions set status = 'suspended' where tenant_id = :tenant_a;
select is(pg_temp.run(:'fifth'::date + 14, '06:00'), 0, 'a company that is suspended gets none');
update public.tenant_subscriptions set status = 'active' where tenant_id = :tenant_a;

select is(pg_temp.run(:'fifth'::date + 15, '06:00'), 1, 'today''s');
select pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'p3', 'reason', 'Test over'));

-- ============================================================= somebody or something in the way
delete from app.recurring_runs;
select pg_temp.confirmed() as p4 \gset
update public.customer_addresses set deleted_at = now(), deleted_by = :a_owner, delete_reason = 'Moved' where id = :addr;
select is(pg_temp.run(:'fifth'::date - 2), 0, 'the address was removed: no order');
select is(pg_temp.plan_says(:'p4') || ' / ' || pg_temp.items(:'p4'), 'paused address_gone next - / recurring_confirm done, recurring_problem open', 'the plan stands still and the desk has a task');
update public.customer_addresses set deleted_at = null, deleted_by = null, delete_reason = null where id = :addr;
select pg_temp.act(:a_reception, 'resume', jsonb_build_object('plan_id', :'p4', 'reason', 'Address is back'));
update public.staff_profiles set status = 'disabled', disabled_at = now(), disabled_reason = 'Left' where id = :a_reception;
select is(pg_temp.run(:'fifth'::date - 2, '12:00'), 1, 'the person who signed them up has left: the order comes all the same');

-- =========================================================================================== the end
select ends_on as p4_end from public.recurring_plans where id = :'p4' \gset
select is((select pg_temp.run(:'p4_end'::date - 8) is not null), true, 'eight days before the end');
select is((select count(*)::int from public.follow_up_items where recurring_plan_id = :'p4' and kind = 'plan_expiry_reminder'), 0, 'nobody is reminded yet');
select is((select pg_temp.run(:'p4_end'::date - 7) is not null), true, 'seven days before');
select is((select count(*)::int || ' ' || count(assigned_staff_id) from public.follow_up_items where recurring_plan_id = :'p4' and kind = 'plan_expiry_reminder' and status = 'open'), '1 0', 'one reminder; its person has left, so it is for the whole desk');
select ok(exists (select 1 from public.notifications where event_key = 'jobs.recurring_ending' and record_id = :'p4' and recipient_staff_id = :a_manager), 'and the manager is told instead');
select is((select pg_temp.run(:'p4_end'::date - 6) is not null and (select count(*) = 1 from public.follow_up_items where recurring_plan_id = :'p4' and kind = 'plan_expiry_reminder')), true, 'once');
select is((select pg_temp.run(:'p4_end'::date) is not null), true, 'the last day');
select is((select status from public.recurring_plans where id = :'p4'), 'active', 'still counts');
select is((select pg_temp.run(:'p4_end'::date + 1) is not null), true, 'the day after');
select is((select concat_ws(' ', status, due_on) from public.recurring_plans where id = :'p4'), 'expired', 'it has ended');
select is((select status from public.follow_up_items where recurring_plan_id = :'p4' and kind = 'plan_expired_message'), 'open', 'a message to the customer is ready for the desk');
update public.staff_profiles set status = 'active', disabled_at = null, disabled_reason = null where id = :a_reception;

-- A last date that falls on a closed day goes past the end; a date moved past the end is waited for.
select pg_temp.confirmed(jsonb_build_object('ends_on', :'fifth')) as p5 \gset
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (:tenant_a, :a_branch_parent, :'fifth', 'Holiday');
select is(pg_temp.run(:'fifth'::date - 2, '15:00'), 1, 'the only date is a holiday');
select is(pg_temp.orders(:'p5'), '05>06', 'the customer was promised it: the day after the plan ends');
select pg_temp.confirmed(jsonb_build_object('ends_on', :'fifth')) as p6 \gset
select pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p6', 'original_on', :'fifth', 'new_on', :'fifth'::date + 6, 'reason', 'Later'));
select is((select pg_temp.run(:'fifth'::date + 1, '15:00') is not null and (select status = 'active' from public.recurring_plans where id = :'p6')), true, 'the end has passed, one moved date is still to come');
select is(pg_temp.run(:'fifth'::date + 4, '15:00'), 1, 'it is made');
select is((select status from public.recurring_plans where id = :'p6'), 'expired', 'and then the plan ends');
-- Never confirmed: it ends, and the customer gets no message.
select pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('ends_on', :'fifth'::date + 3))); select pg_temp.last_id() as p7 \gset
select is((select pg_temp.run(:'fifth'::date + 5, '18:00') is not null), true, 'after the end');
select is((select status from public.recurring_plans where id = :'p7') || ' / ' || pg_temp.items(:'p7'), 'expired / recurring_confirm cancelled', 'a plan nobody confirmed just ends');

-- ================================================================================= reminder plans
select pg_temp.confirmed('{"plan_type": "reminder"}') as p8 \gset
select is(pg_temp.run(:'fifth'::date - 2, '19:00'), 0, 'a reminder plan makes no order');
select is(pg_temp.items(:'p8'), 'recurring_confirm done, reminder_plan_call open', 'but a call to make');
select is((select pg_temp.run(:'fifth'::date - 2, '20:30') = 0 and pg_temp.items(:'p8') = 'recurring_confirm done, reminder_plan_call open'), true, 'once');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p8', 'outcome', 'confirmed')), 'saved', 'the customer wants it');
select is((select for_on from public.recurring_plan_calls where plan_id = :'p8' and call_purpose = 'reminder'), :'fifth'::date, 'the call is written for the date it was about, not for the next one');
select is(pg_temp.items(:'p8'), 'recurring_confirm done, reminder_plan_call done', 'the call is done; the plan goes on');
select pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'p8', 'reason', 'Test over'));

-- =========================================================== a plan just changed does not wait an hour
delete from app.recurring_runs;
insert into app.recurring_runs (tenant_id, finished_at, finished_on) values (:tenant_a, now(), :'today');
select pg_temp.confirmed(jsonb_build_object('first_on', :'today', 'repeat_unit', 'week')) as p9 \gset
select is(app.run_recurring_orders(now(), '1 minute'), 1, 'confirmed for today: the order comes with the next minute');
-- One plan that cannot be made does not keep the others waiting.
select pg_temp.confirmed(jsonb_build_object('first_on', :'today', 'repeat_unit', 'week')) as p10 \gset
create function pg_temp.break() returns trigger language plpgsql as $$ begin if new.recurring_plan_id::text = current_setting('test.broken') then raise exception 'broken on purpose'; end if; return new; end; $$;
create trigger zz_break before insert on public.jobs for each row execute function pg_temp.break();
select set_config('test.broken', :'p10', true);
select pg_temp.confirmed(jsonb_build_object('first_on', :'today', 'repeat_unit', 'week')) as p11 \gset
set client_min_messages = error;
select is(app.run_recurring_orders(now(), '1 minute'), 1, 'one of two is made');
select is(pg_temp.orders(:'p10') || ' ' || (select times from app.job_failures where part = 'recurring_orders' order by last_at desc limit 1), '- 1', 'the other is written down as failed');
select set_config('test.broken', '', true);
select is(app.run_recurring_orders(now() + interval '61 minutes', '1 minute'), 1, 'and made an hour later');
reset client_min_messages;

-- The every-minute job calls it, once, and a removed company leaves nothing behind.
select is((length(d) - length(replace(d, 'app.run_recurring_orders(', ''))) / length('app.run_recurring_orders('), 1, 'part of the one every-minute job') from pg_get_functiondef('app.run_every_minute(timestamptz)'::regprocedure) d;
select ok(pg_get_functiondef('app.p4_remove_tenant_data(uuid)'::regprocedure) like '%delete from app.recurring_runs%', 'removed with its company');
select ok('jobs.recurring_paused' = any (app.push_events()) and not 'jobs.recurring_made' = any (app.push_events()), 'only what needs somebody goes to the phone');

select * from finish();
rollback;
