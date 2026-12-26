-- M4B (DL-5931 to DL-5933): a bell when a call-back is due today, a phone alert for new orders for who chooses it, and
-- a person's own name and phone.
begin;
\ir _fixtures.psql

select plan(68);

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  execute format('select public.%I($1, $2, $3, $4)', p_door) into v
    using (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.48'::inet, p_action, p_args;
  return coalesce(v -> 'data', v);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('no', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
end;
$$;
create function pg_temp.sql_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql;
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  return sqlstate;
end;
$$;
create function pg_temp.entry(p_mobile text, p_more jsonb default '{}') returns uuid
language plpgsql as $$
declare v jsonb;
begin
  v := pg_temp.act('jobs_action', 'd1c00000-0000-4000-8000-000000000001', 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
    'mobile', p_mobile, 'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes',
    'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')) || p_more));
  return (v #>> '{jobs,0,id}')::uuid;
end;
$$;

-- ---------------------------------------------------------------- a call-back is due today
-- 26 December, 10:00 in India: the morning of the day.
\set morning '''2026-12-26 04:30:00+00'''
create temp table o as select what, pg_temp.entry(mobile) as id from (values
  ('today', '9811100301'), ('tomorrow', '9811100302'), ('done', '9811100303'), ('moved', '9811100304'), ('early', '9811100305')) x(what, mobile);
create function pg_temp.id_of(p text) returns uuid language sql as $$ select id from o where what = p $$;
update public.jobs j set is_deferred = true, defer_reason = 'will_call_back', first_entry_by = :a_reception,
  call_back_on = case o.what when 'tomorrow' then date '2026-12-27' else date '2026-12-26' end
from o where o.id = j.id;
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'customer_cancelled' where id = pg_temp.id_of('done');
update public.jobs set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'ready') where id = pg_temp.id_of('moved');
create function pg_temp.told(p_what text) returns text language sql as $$
  select coalesce(string_agg(sp.username, ' ' order by sp.username), '') from public.notifications n
  join public.staff_profiles sp on sp.id = n.recipient_staff_id
  where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of(p_what) $$;

select is(app.run_callback_reminders(timestamptz '2026-12-26 01:00:00+00'), 0, 'nobody is told before 8 in the morning of the company');
select is(app.run_callback_reminders(:morning), 2, 'two orders have a call-back today');
select ok((select bool_and(pg_temp.told('today') like '%' || sp.username || '%') from public.staff_profiles sp where sp.id in (:a_reception)),
  'the person who took the entry and the front desk are told');
select is((select count(*)::integer from public.notifications n where n.event_key = 'jobs.callback_due' and n.recipient_staff_id = :a_reception
           and n.record_id = pg_temp.id_of('today')), 1, 'once, although the same person is both');
select is(pg_temp.told('tomorrow'), '', 'not for a call-back of tomorrow');
select is(pg_temp.told('done'), '', 'not for a cancelled order');
select is(pg_temp.told('moved'), '', 'not for an order that went on');
select is((select array_agg(distinct n.link_path || ' ' || (n.params ->> 'job_number')) from public.notifications n
           where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of('today')),
  (select array['/jobs/' || j.id || ' ' || j.job_number] from public.jobs j where j.id = pg_temp.id_of('today')), 'the bell names the order and opens it');
select is(app.run_callback_reminders(timestamptz '2026-12-26 12:00:00+00'), 0, 'a second run on the same day tells nobody again');
select is(app.run_callback_reminders(timestamptz '2026-12-27 04:30:00+00'), 1, 'the next morning the next order');
select isnt(pg_temp.told('tomorrow'), '', 'is told');
update public.jobs set call_back_on = date '2026-12-29' where id = pg_temp.id_of('today');
select is(app.run_callback_reminders(timestamptz '2026-12-29 04:30:00+00'), 1, 'an order put off again is told again on its new day');

-- Who: the person who took it, also when they are not at the desk; never someone who left; never another company.
update public.jobs set call_back_on = date '2026-12-30', first_entry_by = :a_field1 where id = pg_temp.id_of('early');
select is(app.run_callback_reminders(timestamptz '2026-12-30 04:30:00+00'), 1, 'an order taken by somebody else');
select ok(exists (select 1 from public.notifications n where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of('early')
                  and n.recipient_staff_id = :a_field1), 'tells that person');
select ok(exists (select 1 from public.notifications n where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of('early')
                  and n.recipient_staff_id = :a_reception), 'and the front desk');
select ok(not exists (select 1 from public.notifications n where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of('early')
                      and n.recipient_staff_id = :a_field2), 'and nobody who is not at the desk');
select is((select count(*) from public.notifications n where n.event_key = 'jobs.callback_due' and n.tenant_id <> :tenant_a), 0::bigint, 'and no other company');
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_field1;
update public.jobs set call_back_on = date '2026-12-31' where id = pg_temp.id_of('early');
select is(app.run_callback_reminders(timestamptz '2026-12-31 04:30:00+00'), 1, 'when that person has left');
select is((select count(*) from public.notifications n where n.event_key = 'jobs.callback_due' and n.record_id = pg_temp.id_of('early')
           and n.recipient_staff_id = :a_field1), 1::bigint, 'only the front desk is told');
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_field1;
select ok(not has_function_privilege('authenticated', 'app.run_callback_reminders(timestamptz)', 'execute'), 'nobody runs it by hand');
select is((select count(*) from cron.job where jobname = 'homedesk-callback-reminders' and active), 1::bigint, 'it runs by itself');

-- Whoever is told can open that order: nobody learns of an order from the bell that they may not see.
create function pg_temp.sees(p_user uuid, p_job uuid) returns boolean language plpgsql as $$
declare v boolean;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select exists (select 1 from public.jobs j where j.id = p_job) into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select is((select count(*) from (select distinct n.recipient_staff_id as who, n.record_id as job from public.notifications n where n.event_key = 'jobs.callback_due') x
           where not pg_temp.sees(x.who, x.job)), 0::bigint, 'everybody who was told of a call-back may open that order');
select is((select count(*) from (select distinct n.recipient_staff_id as who, n.record_id as job from public.notifications n where n.event_key = 'jobs.new_job') x
           where not pg_temp.sees(x.who, x.job)), 0::bigint, 'and the same for a new order');
select is((select string_agg(distinct k, ' ' order by k) from public.notifications n, jsonb_object_keys(n.params) k where n.event_key in ('jobs.callback_due', 'jobs.new_job')),
  'job_number on workspace', 'they carry the number of the order, the day and the workspace, nothing about the customer');

-- ---------------------------------------------------------------- a phone alert for new orders
select is((select count(new_order_alert_since) from public.staff_profiles), 0::bigint, 'it is off for everybody until they choose it');
create function pg_temp.subscribe(p_staff uuid) returns void language sql as $$
  insert into public.push_subscriptions (tenant_id, staff_id, endpoint, p256dh_key, auth_key)
  select sp.tenant_id, sp.id, 'https://push.example.com/' || sp.id, repeat('k', 60), repeat('a', 20) from public.staff_profiles sp where sp.id = p_staff $$;
select pg_temp.subscribe(:a_reception), pg_temp.subscribe(:a_manager);
-- What waited before this test goes out first.
select count(*) >= 0 as cleared from public.push_take_due(:tenant_a, 1000) \gset
insert into o select 'before', pg_temp.entry('9811100311');
select ok(exists (select 1 from public.notifications n where n.event_key = 'jobs.new_job' and n.record_id = pg_temp.id_of('before')
                  and n.recipient_staff_id = :a_reception), 'a new order rings the bell of the front desk');
select is((select count(*) from public.push_take_due(:tenant_a, 1000)), 0::bigint, 'and no phone, as long as nobody chose it');
select is(pg_temp.act('admin_action', :a_reception, 'save_my_new_order_alert', '{"on": true}'), '{"on": true}', 'reception chooses a phone alert for new orders');
select is((select count(*) from public.push_take_due(:tenant_a, 1000)), 0::bigint, 'orders from before the choice do not come all at once');
update public.staff_profiles set new_order_alert_since = now() - interval '1 second' where id = :a_reception;
update public.notifications set pushed_at = now() where event_key = 'jobs.new_job';
insert into o select 'after', pg_temp.entry('9811100312');
create temp table pushed as select n.record_id, n.recipient_staff_id, p.endpoint
  from public.push_take_due(:tenant_a, 1000) p left join public.notifications n on n.id = p.notification_id;
select is((select count(*) from pushed), 1::bigint, 'the next new order goes to one phone');
select ok(exists (select 1 from pushed where record_id = pg_temp.id_of('after') and recipient_staff_id = :a_reception
                  and endpoint = 'https://push.example.com/' || :a_reception), 'of the person who chose it');
select ok(exists (select 1 from public.notifications n where n.record_id = pg_temp.id_of('after') and n.event_key = 'jobs.new_job' and n.recipient_staff_id = :a_manager)
          and not exists (select 1 from pushed where recipient_staff_id = :a_manager), 'the manager who did not choose it hears it on the bell only');
select is((select new_order_alert_since from public.staff_profiles where id = :a_manager), null, 'and the choice is each person''s own');
select is(pg_temp.act('admin_action', :a_reception, 'save_my_new_order_alert', '{"on": true}'), '{"on": true}', 'choosing it twice');
select is((select new_order_alert_since from public.staff_profiles where id = :a_reception), now() - interval '1 second', 'keeps the first moment');
update public.tenant_settings set is_push_notifications_on = false where tenant_id = :tenant_a;
insert into o select 'company off', pg_temp.entry('9811100314');
select is((select count(*) from public.push_take_due(:tenant_a, 1000)), 0::bigint, 'when the company switches all push alerts off, the choice sends nothing');
update public.tenant_settings set is_push_notifications_on = true where tenant_id = :tenant_a;
select is((select count(*) from public.push_take_due(:tenant_a, 1000)), 0::bigint, 'and those orders do not come later');
-- The company's switch for this event: on is for everybody, off leaves each person's own choice.
create temp table me as select :a_reception::uuid as who;
create function pg_temp.reached() returns text language sql as $$
  select coalesce(string_agg(sp.id::text, ' ' order by sp.id), '') from public.push_take_due((select tenant_id from public.staff_profiles where id = (select who from me)), 1000) p
  join public.notifications n on n.id = p.notification_id join public.staff_profiles sp on sp.id = n.recipient_staff_id $$;
insert into public.notification_rules (tenant_id, event_key, channel, is_on) values (:tenant_a, 'jobs.new_job', 'push', true);
insert into o select 'all on', pg_temp.entry('9811100315');
select is(pg_temp.reached(), (select string_agg(x::text, ' ' order by x) from unnest(array[:a_reception, :a_manager]::uuid[]) x), 'switched on by the company: everybody who is told on the bell');
update public.notification_rules set is_on = false where tenant_id = :tenant_a and event_key = 'jobs.new_job' and channel = 'push';
insert into o select 'all off', pg_temp.entry('9811100316');
select is(pg_temp.reached(), (select who::text from me), 'switched off by the company: only the person who chose it');
-- A fault in the alert rule never stops an order.
alter function app.new_order_alert_on(uuid, uuid, text, timestamptz) rename to new_order_alert_gone;
insert into o select 'broken', pg_temp.entry('9811100317');
select ok(exists (select 1 from public.notifications n where n.event_key = 'jobs.new_job' and n.record_id = pg_temp.id_of('broken') and n.recipient_staff_id = :a_reception),
  'the order is saved and the bell rings, even when the phone alert cannot be decided');
alter function app.new_order_alert_gone(uuid, uuid, text, timestamptz) rename to new_order_alert_on;
select is(pg_temp.act('admin_action', :a_reception, 'save_my_new_order_alert', '{"on": false}'), '{"on": false}', 'it can be switched off');
insert into o select 'off', pg_temp.entry('9811100313');
select is((select count(*) from public.push_take_due(:tenant_a, 1000)), 0::bigint, 'and no phone is reached any more');
select is(pg_temp.act('admin_action', :a_reception, 'save_my_new_order_alert', '{"on": "maybe"}') ->> 'no', 'value_invalid', 'only yes or no');
select is(pg_temp.act('admin_action', :a_reception, 'save_my_new_order_alert', '{}') ->> 'no', 'value_invalid', 'and something must be said');
select is(pg_temp.sql_as(:a_owner, format('update public.staff_profiles set new_order_alert_since = now() where id = %L', :a_reception)), '42501',
  'nobody chooses it for another person, not even the Owner');
select is(pg_temp.sql_as(:a_reception, format('update public.staff_profiles set new_order_alert_since = now() where id = %L', :a_reception)), '42501',
  'and it is never written past the page');

-- ---------------------------------------------------------------- own name and phone
create function pg_temp.mine(p_user uuid, p_name text, p_mobile text) returns text language sql as $$
  select coalesce(r ->> 'no', 'ok') from pg_temp.act('admin_action', p_user, 'save_my_details', jsonb_build_object('full_name', p_name, 'mobile', p_mobile)) r $$;
create temp table was as select * from public.staff_profiles where id = :a_reception;
select is(pg_temp.mine(:a_reception, '  Renu   Sample ', '98111 00321'), 'ok', 'reception corrects their own name and phone');
select is((select full_name || ' ' || mobile from public.staff_profiles where id = :a_reception), 'Renu Sample +919811100321', 'both are stored clean');
select is((select to_jsonb(s) - 'full_name' - 'mobile' - 'updated_at' - 'new_order_alert_since' from public.staff_profiles s where id = :a_reception),
  (select to_jsonb(w) - 'full_name' - 'mobile' - 'updated_at' - 'new_order_alert_since' from was w), 'and nothing else changed');
select is((select count(*) from public.activity_log a where a.record_id = :a_reception and a.created_by = :a_reception
           and a.created_at >= now() and a.action = 'access.staff.updated' and a.new_values ? 'full_name'), 1::bigint, 'the activity log has it, once, with who did it');
select is((select count(*) from public.notifications n where n.event_key = 'access.contact_changed' and n.recipient_staff_id = :a_reception), 0::bigint,
  'no bell for what the person did');
select is(pg_temp.mine(:a_field2, 'Binu Sample', '+919811100322'), 'ok', 'field staff too');
select is(pg_temp.mine(:a_reception, 'R', '9811100321'), 'name_invalid', 'a name has two letters');
select is(pg_temp.mine(:a_reception, null, '9811100321'), 'name_invalid', 'and is not empty');
select is(pg_temp.mine(:a_reception, repeat('x', 121), '9811100321'), 'name_invalid', 'and not longer than 120');
select is(pg_temp.mine(:a_reception, 'Renu Sample', '12'), 'mobile_invalid', 'a phone number is complete');
select is(pg_temp.mine(:a_reception, 'Renu Sample', ''), 'mobile_invalid', 'and cannot be taken away');
select is(pg_temp.mine(:a_reception, 'Renu Sample', '+919811100322'), 'mobile_taken', 'not the number of a colleague: it can be a sign-in name');
-- People of two companies with one number could neither sign in with it (app.auth_find_staff).
update public.staff_profiles set mobile = '+919811100377' where id = :b_owner;
update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id in (:tenant_a, :tenant_b);
select is(pg_temp.mine(:a_reception, 'Renu Sample', '+919811100377'), 'mobile_not_usable', 'nor one that signs somebody in at another company');
select is(app.auth_find_staff('+919811100377'), (:b_owner)::uuid, 'who still signs in with it');
update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id = :tenant_b;
select is(pg_temp.mine(:a_reception, 'Renu Sample', '+919811100377'), 'ok', 'a number that signs nobody in elsewhere is free');
select is(pg_temp.mine(:a_reception, 'Renu Sample', '+919811100321'), 'ok', 'and can be changed back');
select is((select full_name || ' ' || mobile from public.staff_profiles where id = :a_reception), 'Renu Sample +919811100321', 'a refusal changes nothing');
select is(pg_temp.act('admin_action', :a_reception, 'save_my_details', jsonb_build_object('full_name', 'Renu Two', 'mobile', '9811100321', 'staff_id', :a_manager,
  'role_id', (select role_id from public.staff_profiles where id = :a_owner), 'email', 'x@example.com')) ->> 'staff_id', (:a_reception)::uuid::text, 'other fields sent along');
select ok((select s.role_id = w.role_id and s.email is not distinct from w.email and s.full_name = 'Renu Two' from public.staff_profiles s, was w where s.id = w.id),
  'are not looked at');
select ok((select full_name from public.staff_profiles where id = :a_manager) <> 'Renu Two', 'nobody else is touched');
select is(pg_temp.sql_as(:a_reception, format('update public.staff_profiles set full_name = %L where id = %L', 'Past The Page', :a_reception)), '42501',
  'the table itself stays closed');
-- A bell about changed contact details opens a page that exists.
update public.staff_profiles set mobile = '+919811100399' where id = :a_field2;
select is((select n.link_path from public.notifications n where n.event_key = 'access.contact_changed' and n.recipient_staff_id = :a_field2
           order by n.created_at desc limit 1), '/me', 'the bell about a changed phone opens My profile');

select * from finish();
rollback;
