-- Day-end auto-close of orders (DL-2520 to DL-2524, DL-2535 to DL-2538) and the daily demo data of sandbox companies
-- (DL-2530 to DL-2534, DL-2539, DL-2540). Two-tenant: neither ever touches a company it was not switched on for.
begin;
\ir _fixtures.psql

select plan(58);

create temp table t as
select (select j.id from public.jobs j where j.tenant_id = :tenant_a and j.job_number = 'LS-000001') as a_job,
       (select j.id from public.jobs j where j.tenant_id = :tenant_a and j.job_number = 'PD-000001') as a_lead,
       (select j.id from public.jobs j where j.tenant_id = :tenant_b and j.job_number = 'TD-000001') as b_job,
       ((app.tenant_today(:tenant_a) + 1) + time '23:59') at time zone 'Asia/Kolkata' as moment;
grant select on t to service_role, authenticated;

-- ---------------------------------------------------------------------------
-- 1. The setting
-- ---------------------------------------------------------------------------
select is((select count(*)::int from public.tenant_settings where is_auto_close_on), 0, 'auto-close is off for every company by default');
select is((select auto_close_at from public.tenant_settings where tenant_id = :tenant_a), time '23:59', 'the default time is 11:59 PM');

-- Both tenants' open orders are ready to complete (invoice and payment), as a person would leave them.
select pg_temp.money_settle(:a_manager, (select a_job from t));
select pg_temp.money_settle(:b_owner, (select b_job from t));
select set_config('request.jwt.claims', '', true);

select is(app.run_order_auto_close((select moment from t) + interval '1 minute'), 0, 'switched off: the run closes nothing');

-- ---------------------------------------------------------------------------
-- 2. The Owner's door
-- ---------------------------------------------------------------------------
select pg_temp.login_as(:a_manager);
set local role service_role;
select throws_ok(format($$select public.auto_close_action(%L, null, 'save', '{"is_on": true, "at": "23:59"}')$$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id'),
                 '42501', null, 'a branch manager cannot switch auto-close on');
reset role;
select pg_temp.login_as(:a_owner);
set local role service_role;
select lives_ok(format($$select public.auto_close_action(%L, null, 'save', '{"is_on": true, "at": "23:59:40"}')$$,
                       current_setting('request.jwt.claims')::jsonb ->> 'session_id'),
                'the Owner switches auto-close on');
select throws_ok(format($$select public.auto_close_action(%L, null, 'save', '{"is_on": true, "at": "late"}')$$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id'),
                 '22023', null, 'a time that is not a time of day is refused');
select throws_ok(format($$select public.auto_close_action(%L, null, 'save', '{"is_on": true, "at": "03:00"}')$$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id'),
                 '22023', 'Choose a time between 6:00 PM and 11:59 PM.',
                 'a time after midnight is refused: the close always ends the same day');
select throws_ok(format($$select public.auto_close_action(%L, null, 'save', '{"is_on": true, "at": "17:59"}')$$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id'),
                 '22023', 'Choose a time between 6:00 PM and 11:59 PM.', 'and so is a time before 6 PM');
select is(public.keyed_action('auto_close_action', (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, null,
                              'save', '{"is_on": true, "at": "23:59"}', '7c9e0000-0000-4000-8000-0000000a0c01'),
          '{"ok": true}'::jsonb, 'the screen saves through the one-time key door');
select is(public.keyed_action('auto_close_action', (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, null,
                              'save', '{"is_on": true, "at": "23:59"}', '7c9e0000-0000-4000-8000-0000000a0c01'),
          '{"ok": true}'::jsonb, 'the same key again answers the same and saves nothing new');
reset role;
select throws_ok($$update public.tenant_settings set auto_close_at = '02:00' where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$,
                 '23514', null, 'the database itself keeps the time in the evening');
select ok((select auto_close_set_at is not null from public.tenant_settings where tenant_id = :tenant_a),
          'the time of the save is kept');
select set_config('request.jwt.claims', '', true);
select is((select auto_close_at from public.tenant_settings where tenant_id = :tenant_a), time '23:59', 'the time is kept to the minute');
select is((select is_auto_close_on from public.tenant_settings where tenant_id = :tenant_b), false, 'the other company is unchanged');

-- The run is part of the one every-minute job (DL-2832), not a job of its own.
select ok((select count(*)::int from cron.job where jobname = 'homedesk-order-auto-close') = 0
          and (select count(*)::int from cron.job where jobname = 'homedesk-every-minute' and command ilike '%app.run_every_minute()%') = 1
          and ((select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = 'run_every_minute') ~ ('app\.' || 'run_order_auto_close' || '\(')),
          'the auto-close run is part of the one every-minute job');

set local role authenticated;
select throws_ok($$select app.run_order_auto_close()$$, '42501', null, 'a signed-in person cannot start the run');
select throws_ok($$select public.auto_close_action(gen_random_uuid(), null, 'save', '{}')$$, '42501', null,
                 'a signed-in person cannot call the door directly');
reset role;

-- ---------------------------------------------------------------------------
-- 3. The run
-- ---------------------------------------------------------------------------
-- An order for a later day, created now.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by)
select j.tenant_id, j.branch_id, j.workspace_id, app.jobs_next_number(j.tenant_id, j.workspace_id), j.customer_id, 'phone',
       app.tenant_today(:tenant_a) + 5, 'Later order', false, app.jobs_tag_stage(j.tenant_id, j.workspace_id, 'new'),
       j.first_entry_by
from public.jobs j where j.id = (select a_job from t);

select is(app.run_order_auto_close((select moment from t) - interval '1 minute'), 0, 'before the time nothing is closed');
select is(app.run_order_auto_close((select moment from t) + interval '2 hours'), 0,
          'more than an hour after the time nothing is closed (a payment taken next morning does not close the order)');
-- A close moment that passed before the setting was saved is not acted on (DL-2537).
update public.tenant_settings set auto_close_set_at = (select moment from t) + interval '10 seconds' where tenant_id = :tenant_a;
select is(app.run_order_auto_close((select moment from t) + interval '1 minute'), 0,
          'a close moment that passed before the setting was switched on is not acted on');
update public.tenant_settings set auto_close_set_at = now() where tenant_id = :tenant_a;

-- Late-delivery compensation is set up and the order went out hours before the close (DL-2536).
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;
update public.compensation_settings set compensation_kind = 'points', compensation_points = 20, promised_minutes = 60,
                                        needs_approval = true
where tenant_id = :tenant_a;
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by)
select j.tenant_id, j.branch_id, j.workspace_id, app.jobs_next_number(j.tenant_id, j.workspace_id), j.customer_id, 'phone',
       app.tenant_today(:tenant_a), 'Late order', false, app.jobs_tag_stage(j.tenant_id, j.workspace_id, 'new'),
       j.first_entry_by
from public.jobs j where j.id = (select a_job from t);
select pg_temp.money_settle(:a_manager, (select id from public.jobs where needs_text = 'Late order'));
select set_config('request.jwt.claims', '', true);
update public.jobs set dispatched_at = (select moment from t) - interval '5 hours' where needs_text = 'Late order';

select is(app.run_order_auto_close((select moment from t) + interval '1 minute'), 2, 'at the time the two ready orders are closed');
select is((select count(*)::int from public.compensations c join public.jobs j on j.id = c.job_id
           where j.needs_text = 'Late order' and j.completed_at is not null), 0,
          'the day-end close gives no late-delivery compensation');
select is(coalesce(current_setting('app.auto_close_run', true), 'off'), 'off', 'and the day-end mark ends with the step');

select is((select (j.completed_at is not null, j.completed_by, s.tag)::text from public.jobs j
           join public.workspace_stages s on s.id = j.stage_id where j.id = (select a_job from t)),
          (true, null::uuid, 'completed')::text, 'it is Completed, by nobody (the system)');
select is((select count(*)::int from public.job_stage_history where job_id = (select a_job from t) and event = 'auto_closed'
           and reason = 'day_end' and created_by is null), 1, 'its history says it was closed automatically at day end');
select is((select is_pending_lead from public.jobs where id = (select a_lead from t)), true, 'a pending lead is never closed');
select is((select count(*)::int from public.jobs where tenant_id = :tenant_a and needs_text = 'Later order' and completed_at is null), 1,
          'an order for a later day is not closed');
select is((select completed_at from public.jobs where id = (select b_job from t)), null,
          'the other company''s ready order is untouched (its switch is off)');
select is((select count(*)::int from public.job_stage_history where tenant_id = :tenant_b and event in ('auto_closed', 'auto_close_skipped')), 0,
          'and nothing is written in its history');
select ok((select count(*) from public.activity_log where tenant_id = :tenant_a and record_id = (select a_job from t)) > 0,
          'the change is in the activity log');

-- The same late order completed by a person still gets its compensation (the rule is only skipped
-- for the day-end close).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by)
select j.tenant_id, j.branch_id, j.workspace_id, app.jobs_next_number(j.tenant_id, j.workspace_id), j.customer_id, 'phone',
       app.tenant_today(:tenant_a), 'Control order', false, app.jobs_tag_stage(j.tenant_id, j.workspace_id, 'new'),
       j.first_entry_by
from public.jobs j where j.id = (select a_job from t);
update public.jobs set dispatched_at = now() - interval '5 hours' where needs_text = 'Control order';
update public.jobs set stage_id = app.jobs_tag_stage(tenant_id, workspace_id, 'completed'), completed_at = now()
where needs_text = 'Control order';
select is((select count(*)::int from public.compensations c join public.jobs j on j.id = c.job_id where j.needs_text = 'Control order'), 1,
          'a late order completed by a person still gets its compensation');

-- An open order a rule stops (no invoice, nothing paid) stays open, noted once per day.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by)
select j.tenant_id, j.branch_id, j.workspace_id, app.jobs_next_number(j.tenant_id, j.workspace_id), j.customer_id, 'phone',
       app.tenant_today(:tenant_a), 'Unpaid order', false, app.jobs_tag_stage(j.tenant_id, j.workspace_id, 'new'),
       j.first_entry_by
from public.jobs j where j.id = (select a_job from t);
select is(app.run_order_auto_close((select moment from t) + interval '2 minutes'), 0, 'an order with no invoice is not closed');
select is((select reason from public.job_stage_history h join public.jobs j on j.id = h.job_id
           where j.needs_text = 'Unpaid order' and h.event = 'auto_close_skipped'), 'invoice_missing',
          'its history says why');
select is(app.run_order_auto_close((select moment from t) + interval '3 minutes'), 0, 'the next minute changes nothing');
select is((select count(*)::int from public.job_stage_history h join public.jobs j on j.id = h.job_id
           where j.needs_text = 'Unpaid order' and h.event = 'auto_close_skipped'), 1, 'and the reason is noted only once');

-- ---------------------------------------------------------------------------
-- 4. Demo data: sandbox companies only
-- ---------------------------------------------------------------------------
create temp table b_before as
select (select count(*) from public.jobs where tenant_id = :tenant_b) as jobs,
       (select count(*) from public.payments where tenant_id = :tenant_b) as pays,
       (select count(*) from public.customers where tenant_id = :tenant_b) as customers,
       (select count(*) from public.job_stage_history where tenant_id = :tenant_b) as history;

select throws_ok($$select app.demo_refresh('d1000000-0000-4000-8000-000000000000')$$, '42501', null,
                 'a company whose demo data is off is never filled');
select is(app.run_demo_refresh(), 0, 'the scheduled run does nothing while no sandbox is on');

update public.demo_sandboxes
set is_on = true, days_back = 3, orders_per_day = 18,
    pack = '{"first_names": ["Asha", "Ravi"], "last_names": ["Kumar", "Das"], "areas": ["Lake Road"]}'
where tenant_id = :tenant_a;

select ok((app.demo_refresh(:tenant_a) ->> 'orders')::int >= 4 * 18, 'the sandbox company gets orders for each day');
select is((app.demo_refresh(:tenant_a) ->> 'orders')::int, 0, 'a second run the same day adds nothing');
select ok((select last_run_at is not null and last_error is null from public.demo_sandboxes where tenant_id = :tenant_a),
          'the sandbox row keeps when it ran, with no error');
create temp table demo_before as
select (select count(*) from public.cash_handovers where tenant_id = :tenant_a) as handovers;

-- A field person hands over everything they hold through the desk, before the next night's run.
create temp table held as
select sp.id as staff_id, c.cash_in_hand_amount as amount,
       (select p.branch_id from public.payments p where p.tenant_id = :tenant_a and p.collected_by_staff_id = sp.id limit 1) as branch_id
from public.staff_profiles sp cross join lateral app.money_staff_cash(:tenant_a, sp.id) c
where sp.tenant_id = :tenant_a and c.cash_in_hand_amount > 0
order by c.cash_in_hand_amount desc limit 1;
select ok((select count(*) from held) = 1, 'a field person still holds demo cash (the one left in hand on purpose)');
update public.cash_handover_attempts set status = 'cancelled', ended_at = now()
where tenant_id = :tenant_a and from_staff_id = (select staff_id from held) and status = 'waiting';
insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                           counted_amount, status, expires_at, request_key, created_by)
select '7c9e0000-0000-4000-8000-0000000a0d01', :tenant_a, h.branch_id,
       h.staff_id, :a_cashier, h.amount, h.amount, 'waiting', now() + interval '10 minutes', gen_random_uuid(), h.staff_id
from held h;
insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount, expected_amount,
                                   attempt_id, business_date, request_key, created_by)
select '7c9e0000-0000-4000-8000-0000000a0d02', :tenant_a, a.branch_id, 'staff', a.from_staff_id, a.received_by_staff_id,
       a.counted_amount, a.counted_amount, a.id, app.tenant_today(:tenant_a), gen_random_uuid(), a.received_by_staff_id
from public.cash_handover_attempts a where a.id = '7c9e0000-0000-4000-8000-0000000a0d01';
update public.cash_handover_attempts set status = 'confirmed', ended_at = now(), handover_id = '7c9e0000-0000-4000-8000-0000000a0d02'
where id = '7c9e0000-0000-4000-8000-0000000a0d01';
create temp table held_before as
select count(*) as n,
       (select count(*) from public.cash_handovers where tenant_id = :tenant_a and business_date = app.tenant_today(:tenant_a)) as today_n
from public.cash_handovers where tenant_id = :tenant_a and from_staff_id = (select staff_id from held);
-- The desk closes today for every branch before the next night's run.
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount,
                               request_key, created_by)
select :tenant_a, b.id, app.tenant_today(:tenant_a), 0, 0, gen_random_uuid(), :a_cashier
from public.branches b where b.tenant_id = :tenant_a;

-- The next day: yesterday's demo orders still open are finished first, and yesterday's cash is handed over.
select ok((app.demo_refresh(:tenant_a, now() + interval '1 day') ->> 'settled')::int > 0,
          'the next day''s run finishes the demo orders left open the day before');
select is((select count(*)::int from public.jobs j
           where j.tenant_id = :tenant_a and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
             and not j.is_deferred and j.requested_on < app.tenant_today(:tenant_a) + 1
             and j.id in (select app.demo_id(:tenant_a, 'job|' || (app.tenant_today(:tenant_a) - g)::text || '|' || s)
                          from generate_series(0, 3) g, generate_series(1, 30) s)
             and app.auto_close_blocker(j) = ''), 0,
          'so no demo order of an earlier day stays open without a reason');
select ok((select count(*) from public.cash_handovers where tenant_id = :tenant_a) > (select handovers from demo_before),
          'and the cash collected on the day before is handed over');
select is((select count(*)::int from public.staff_profiles sp cross join lateral app.money_staff_cash(:tenant_a, sp.id) c
           where sp.tenant_id = :tenant_a and c.cash_in_hand_amount < 0), 0,
          'cash a person already handed over is never handed over again (nobody holds less than nothing)');
select is((select count(*) from public.cash_handovers where tenant_id = :tenant_a and from_staff_id = (select staff_id from held)
           ), (select n from held_before),
          'the next run adds no handover for cash the person already handed over at the desk');
select is((select count(*)::int from public.cash_handovers where tenant_id = :tenant_a
           and business_date = app.tenant_today(:tenant_a)), (select today_n::int from held_before),
          'nothing is written into a day the desk has already closed (it goes to the next open day)');
select is((select count(*)::int from public.jobs j where j.tenant_id = :tenant_a and j.is_deferred and j.cancelled_at is null
           and j.call_back_on < app.tenant_today(:tenant_a) + 1
           and j.id in (select app.demo_id(:tenant_a, 'job|' || (app.tenant_today(:tenant_a) - g)::text || '|' || s)
                        from generate_series(0, 3) g, generate_series(1, 30) s)), 0,
          'demo call-backs whose date has passed do not pile up');
select is((select count(*)::int from pg_constraint where condeferrable and not condeferred
           and connamespace in ('public'::regnamespace, 'app'::regnamespace)), 0,
          'every deferrable database rule is checked at the end of the step (the demo run relies on it)');
select lives_ok($$set constraints all immediate$$, 'every money check of the database holds (Pay Later, points, prepaid)');
select is((select count(*)::int from public.jobs j where j.tenant_id = :tenant_a and j.completed_at is not null
           and j.id in (select app.demo_id(:tenant_a, 'job|' || (app.tenant_today(:tenant_a) - g)::text || '|' || s)
                        from generate_series(0, 3) g, generate_series(1, 30) s)
           and cardinality(app.job_money_blockers(j.id)) > 0), 0,
          'every completed demo order is invoiced and fully paid');
select ok((select count(distinct s.tag) from public.jobs j join public.workspace_stages s on s.id = j.stage_id
           where j.tenant_id = :tenant_a and j.created_at >= now() - interval '1 day') >= 5,
          'today''s orders stand in many stages');
select ok((select count(*) from public.cash_handovers where tenant_id = :tenant_a) > 0, 'field staff hand over cash on earlier days');
select is((select (count(*), sum(amount))::text from public.payments where tenant_id = :tenant_b)
          , (select (pays, (select sum(amount) from public.payments where tenant_id = :tenant_b))::text from b_before),
          'the other company''s money is untouched');
select is((select (count(*)::bigint)::text from public.jobs where tenant_id = :tenant_b) || '/' ||
          (select count(*) from public.customers where tenant_id = :tenant_b) || '/' ||
          (select count(*) from public.job_stage_history where tenant_id = :tenant_b),
          (select jobs || '/' || customers || '/' || history from b_before),
          'the other company''s orders, customers and history are untouched');

-- The sandbox list is the platform's: a company's own Owner cannot see or change it.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*)::int from public.demo_sandboxes where tenant_id <> 'd1000000-0000-4000-8000-000000000000'), 0,
          'an Owner sees only their own company on the sandbox list');
select is((select count(*)::int from public.demo_refresh_days where tenant_id <> 'd1000000-0000-4000-8000-000000000000'), 0,
          'and only their own loaded days');
select throws_ok($$update public.demo_sandboxes set is_on = true$$,
                 '42501', null, 'and cannot switch one on');
reset role;

select * from finish();
rollback;
