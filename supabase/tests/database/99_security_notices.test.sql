-- Standard 8.1 §11.3 (DL-5871, card TC-P22M13-29): the three security notices of two-step sign-in go by email
-- too, whatever the company switched off, and a used backup code tells its owner.
begin;
\ir _fixtures.psql

select plan(24);

create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.messaging_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, null, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;
create function pg_temp.waiting(p_event text) returns integer language sql as $$
  select count(*)::int from public.notification_outbox o join public.notifications n on n.id = o.notification_id
  where n.event_key = p_event and o.done_at is null $$;
\set notices 'array[''access.two_factor_required'', ''access.two_factor_reset'', ''access.backup_code_used'']'

select set_eq('select unnest(app.email_always_events())', :notices, 'three notices always go by email');
select is((select count(*)::int from app.notification_catalogue() where event_key = any (app.email_always_events())), 3, 'all of them are events of the product');
select is((select is_email_notifications_on from public.tenant_settings where tenant_id = :tenant_a), false, 'the company has its alert emails off');
select ok(app.notification_channel_on(:tenant_a, x, 'email'), 'still by email: ' || x) from unnest(:notices) x;
select is(app.notification_channel_on(:tenant_a, 'jobs.new_job', 'email'), false, 'every other alert stays off');
select is(app.notification_channel_on(:tenant_a, 'access.two_factor_reset', 'push'), false, 'and their push stays a choice of the company');

-- nobody switches it off
select is(pg_temp.act(:a_owner, 'save_event_channel', '{"event_key":"access.two_factor_reset","channel":"email","is_on":false}'),
  'email_always_on', 'not even the Super Admin switches the email off');
select is(pg_temp.act(:a_owner, 'save_event_channel', '{"event_key":"access.two_factor_reset","channel":"push","is_on":true}'), 'ok',
  'the push of it, yes');
insert into public.notification_rules (tenant_id, event_key, channel, is_on) values (:tenant_a, 'access.two_factor_reset', 'email', false);
select ok(app.notification_channel_on(:tenant_a, 'access.two_factor_reset', 'email'), 'a switch from before does not count either');

-- a used backup code
update public.staff_profiles set email = 'owner@test.invalid' where id = :a_owner;
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes)
select role_id, tenant_id, 'mandatory', array['app'], 0, false, true from public.staff_profiles where id = :a_owner;
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_owner, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 1);
insert into app_auth.backup_codes (user_id, code_hash) select :a_owner, lpad(to_hex(n), 64, '0') from generate_series(1, 10) n;
select gen_random_uuid() as s1 \gset
select public.auth_start_session('staff', :a_owner, :'s1', '10.61.0.1', 'Test', false, null, null, true);
select is(public.auth_two_factor_backup(:'s1', '10.61.0.1', lpad('f', 64, 'f'), null) ->> 'outcome', 'wrong', 'a wrong backup code');
select is(pg_temp.waiting('access.backup_code_used'), 0, 'tells nobody that one was used');
select is((select count(*)::int from public.activity_log where action = 'access.two_factor.failed' and record_id = :a_owner), 1,
  'but the Audit Trail has the failed try');
select is((select new_values ->> 'step' from public.activity_log where action = 'access.two_factor.failed' and record_id = :a_owner), 'backup_code',
  'and what was tried');
select is(public.auth_two_factor_backup(:'s1', '10.61.0.1', lpad(to_hex(3), 64, '0'), null) ->> 'outcome', 'ok', 'a right one opens the account');
select is((select params from public.notifications where event_key = 'access.backup_code_used' and recipient_staff_id = :a_owner), '{"left": "9"}'::jsonb,
  'and its owner is told, with the codes that are left');
select is(pg_temp.waiting('access.backup_code_used'), 1, 'by email too');

-- switching the company's emails off does not throw them away
select is(pg_temp.act(:a_owner, 'save_channels', '{"email":false}'), 'ok', 'the Super Admin switches the alert emails off again');
select is(pg_temp.waiting('access.backup_code_used'), 1, 'the notice still waits to be sent');
select is((select count(*)::int from public.notification_email_take_due(:tenant_a, 200) where event_key = 'access.backup_code_used' and to_email = 'owner@test.invalid'), 1,
  'and the email run takes it, with the address');

-- who was locked by wrong codes is the one who needs the notice most
update public.staff_profiles set email = 'x' || right(id::text, 2) || '@test.invalid', status = case when id = :a_reception then 'locked' else 'disabled' end,
       disabled_at = case when id = :a_cashier then now() end where id in (:a_reception, :a_cashier);
select app.notify(:tenant_a, x, 'access.two_factor_reset', '{}'::jsonb, 'staff_profiles', x, '/me') from unnest(array[:a_reception, :a_cashier]::uuid[]) x;
create temp table sent as select * from public.notification_email_take_due(:tenant_a, 200) where event_key = 'access.two_factor_reset';
select is((select count(*)::int from sent where to_email = 'x03@test.invalid'), 1, 'a locked person gets it');
select is((select count(*)::int from sent where to_email like 'x%' and to_email <> 'x03@test.invalid'), 0, 'a deactivated one does not');
insert into public.notification_rules (tenant_id, event_key, channel, is_on) values (:tenant_a, 'jobs.new_job', 'email', true) on conflict do nothing;
update public.tenant_settings set is_email_notifications_on = true where tenant_id = :tenant_a;
select app.notify(:tenant_a, :a_reception, 'jobs.new_job', '{}'::jsonb, 'staff_profiles', :a_reception, '/me');
select is((select count(*)::int from public.notification_email_take_due(:tenant_a, 200) where to_email is not null), 0, 'other alerts wait for nobody who is locked');

select * from finish();
rollback;
