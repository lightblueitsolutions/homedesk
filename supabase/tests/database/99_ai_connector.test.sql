-- AI connector (DL-1000 to DL-1012): connecting an assistant, its tokens, what it may do, and
-- that it never reaches another company. Runs the server-only steps exactly as the server does.
begin;
\ir _fixtures.psql

select plan(85);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set b_customer '''e2d00000-0000-4000-8000-000000000001'''
\set uri '''https://assistant.test.invalid/callback'''
-- A PKCE pair: challenge = base64url(sha256(verifier)).
\set verifier '''dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk-and-more-text'''

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- 'ok', or the rule key the database refused with (HINT), else the error code.
create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

create function pg_temp.token() returns text language sql as $$ select app.auth_new_token() $$;

-- Connects an assistant for a person end to end, as the server does. Returns the grant id; the
-- tokens are kept in the temp table "tok".
create temp table tok (who text primary key, grant_id uuid, session_id uuid, access text, refresh text);
create function pg_temp.connect(p_who text, p_user uuid, p_client text) returns uuid
language plpgsql as $$
declare
  v_browser uuid := pg_temp.session_of(p_user);
  v_code    text;
  v_redeem  jsonb;
  v_ai      uuid := gen_random_uuid();
  v_access  text := app.auth_new_token();
  v_refresh text := app.auth_new_token();
begin
  perform set_config('request.jwt.claims', '', true);
  v_code := public.ai_authorize(v_browser, '198.51.100.40', p_client, 'https://assistant.test.invalid/callback',
                                app.ai_pkce_s256('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk-and-more-text')) ->> 'code';
  v_redeem := public.ai_redeem_code(v_code, p_client, 'https://assistant.test.invalid/callback',
                                    'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk-and-more-text');
  insert into auth.sessions (id, user_id, created_at) values (v_ai, p_user, now());
  perform set_config('request.jwt.claims', '', true);
  perform public.ai_activate_grant((v_redeem ->> 'grant_id')::uuid, v_ai, '198.51.100.41',
                                   v_access, repeat('s', 40), now() + interval '55 minutes',
                                   v_refresh, repeat('r', 40));
  perform set_config('request.jwt.claims', '', true);
  insert into tok values (p_who, (v_redeem ->> 'grant_id')::uuid, v_ai, v_access, v_refresh);
  return (v_redeem ->> 'grant_id')::uuid;
end;
$$;

-- Runs an account action as the server does (as 60_sign_in): 'ok' or the error code.
create function pg_temp.act(p_user uuid, p_action text, p_staff uuid, p_reason text default null) returns text
language plpgsql as $$
declare v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  begin
    perform public.access_action(v_session, '10.8.8.8', p_action, p_staff, p_reason);
    return 'ok';
  exception when others then
    return sqlstate;
  end;
end;
$$;

-- Acts as a session (the AI one or a browser one) for the following statements.
create function pg_temp.act_as(p_session uuid, p_user uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'session_id', p_session)::text, true);
end;
$$;

-- ---------------------------------------------------------------- rights
select ok(not has_function_privilege('authenticated', 'public.ai_use_token(text, inet, integer, integer)', 'execute')
          and not has_function_privilege('anon', 'public.ai_use_token(text, inet, integer, integer)', 'execute'),
  'signed-in people and visitors cannot check AI tokens themselves');
select ok(not has_function_privilege('authenticated', 'public.ai_authorize(uuid, inet, text, text, text)', 'execute'),
  'nor make sign-in codes');
select ok(not has_function_privilege('authenticated', 'public.ai_connector_action(uuid, inet, text, jsonb)', 'execute'),
  'nor call the settings door');
select ok(has_function_privilege('service_role', 'public.ai_use_token(text, inet, integer, integer)', 'execute'), 'the server can');
select ok(not has_table_privilege('authenticated', 'app_auth.ai_tokens', 'select')
          and not has_table_privilege('service_role', 'app_auth.ai_tokens', 'select'),
  'nobody reads the token table directly');

-- ---------------------------------------------------------------- registration
select is(public.ai_register_client('Bad', array['http://evil.test.invalid/cb'], '198.51.100.9') ->> 'outcome',
  'invalid_redirect_uri', 'a plain-http return address that is not this computer is refused');
select is(public.ai_register_client('Bad', array['https://x.test.invalid/cb#frag'], '198.51.100.9') ->> 'outcome',
  'invalid_redirect_uri', 'a return address with a fragment is refused');
create temp table cl as
select public.ai_register_client(E'Test\nAssistant', array[:uri, 'http://127.0.0.1:33418/cb'], '198.51.100.9') ->> 'client_id' as id;
select ok((select id from cl) ~ '^hdc_', 'an assistant registers');
select is((select public.ai_client((select id from cl)) ->> 'client_name'), 'TestAssistant',
  'its name is kept without control characters');

-- ---------------------------------------------------------------- the switch and the permission
create temp table s as select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_field1) as field,
  pg_temp.session_of(:b_owner) as b_owner, pg_temp.session_of(:a_manager) as manager;
select set_config('request.jwt.claims', '', true);

select is(pg_temp.try(format('select public.ai_authorize(%L, null, %L, %L, %L)', (select owner from s),
          (select id from cl), :uri, app.ai_pkce_s256(:verifier))),
  'connector_off', 'nobody connects while the company switch is off (the default)');

select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select manager from s),
          'set_on', '{"on": true}')), 'not_allowed', 'only the Owner turns the switch on');
select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select owner from s),
          'set_on', '{"on": true}')), 'ok', 'the Owner turns it on');
select is((select is_ai_connector_on from public.tenant_settings where tenant_id = :tenant_a), true, 'it is on');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a
           and action = 'platform.tenant_settings.updated' and new_values ? 'is_ai_connector_on'), 1,
  'turning it on is in the activity log');
select is((select is_ai_connector_on from public.tenant_settings where tenant_id = :tenant_b), false,
  'the other company stays off');

select is(pg_temp.try(format('select public.ai_authorize(%L, null, %L, %L, %L)', (select field from s),
          (select id from cl), :uri, app.ai_pkce_s256(:verifier))),
  'not_allowed', 'a role without "Connect an AI assistant" cannot connect');
select is(pg_temp.try(format('select public.ai_authorize(%L, null, %L, %L, %L)', (select owner from s),
          (select id from cl), 'https://other.test.invalid/cb', app.ai_pkce_s256(:verifier))),
  'client_invalid', 'a return address the assistant did not register is refused');
select is(pg_temp.try(format('select public.ai_authorize(%L, null, %L, %L, %L)', (select b_owner from s),
          (select id from cl), :uri, app.ai_pkce_s256(:verifier))),
  'connector_off', 'the other company''s Owner cannot connect while their switch is off');

-- ---------------------------------------------------------------- code exchange (PKCE)
create temp table c1 as
select public.ai_authorize((select owner from s), null, (select id from cl), :uri, app.ai_pkce_s256(:verifier)) ->> 'code' as code;
select set_config('request.jwt.claims', '', true);
select is(public.ai_redeem_code((select code from c1), (select id from cl), :uri, :verifier || 'x') ->> 'outcome',
  'invalid_grant', 'a wrong PKCE proof is refused');
select is(public.ai_redeem_code((select code from c1), (select id from cl), :uri, :verifier) ->> 'outcome',
  'invalid_grant', 'and it used the code up');

create temp table c2 as
select public.ai_authorize((select owner from s), null, (select id from cl), :uri, app.ai_pkce_s256(:verifier)) ->> 'code' as code;
select set_config('request.jwt.claims', '', true);
update app_auth.ai_auth_codes set expires_at = now() - interval '1 second'
where code_hash = app.auth_hash_token((select code from c2));
select is(public.ai_redeem_code((select code from c2), (select id from cl), :uri, :verifier) ->> 'outcome',
  'invalid_grant', 'an expired code is refused');

-- ---------------------------------------------------------------- a live connection
select ok(pg_temp.connect('owner', :a_owner, (select id from cl)) is not null, 'the Owner connects an assistant');
select is((public.ai_use_token((select access from tok where who = 'owner'), '198.51.100.42') ->> 'outcome'), 'ok',
  'its access token works');
select is((public.ai_use_token((select access from tok where who = 'owner'), null) ->> 'session_id')::uuid,
  (select session_id from tok where who = 'owner'), 'and leads to its own session, not the browser''s');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a
           and action = 'access.ai_connection.connected' and via = 'ai_connector' and created_by = :a_owner), 1,
  'connecting is in the activity log, as the person, marked via AI connector');
select is(public.ai_use_token('not-a-token', null) ->> 'outcome', 'invalid_token', 'a made-up token is refused');
select is(public.ai_use_token((select refresh from tok where who = 'owner'), null) ->> 'outcome', 'invalid_token',
  'a refresh token is not an access token');

-- ---------------------------------------------------------------- what the AI session may do
select pg_temp.act_as((select session_id from tok where who = 'owner'), :a_owner);
select ok(app.session_is_ai_connector(), 'the database knows the request is the assistant''s');
select ok(app.has_permission('jobs.view_queue') and app.has_permission('jobs.create_first_entry')
          and app.has_permission('jobs.move_stage') and app.has_permission('customers.view'),
  'it may read orders and customers, make first entries and move stages');
select ok(not app.has_permission('money.record_payment') and not app.has_permission('money.make_correction')
          and not app.has_permission('jobs.cancel') and not app.has_permission('access.manage_staff')
          and not app.has_permission('access.manage_settings') and not app.has_permission('customers.merge'),
  'but not money, cancelling, staff or settings, even though the person is the Owner');
set local role authenticated;
select is((select count(*)::int from public.customers where tenant_id = :tenant_b), 0,
  'it reads none of the other company''s customers');
select ok((select count(*) from public.customers where id = :a_customer) = 1, 'and does read its own company''s');
select is(pg_temp.try(format('insert into public.customer_notes (tenant_id, customer_id, body) values (%L, %L, %L)',
          :tenant_b, :b_customer, 'Note from AI')), '42501', 'it cannot write into the other company');
select is(pg_temp.try(format('insert into public.customer_notes (tenant_id, customer_id, body) values (%L, %L, %L)',
          :tenant_a, :a_customer, 'Note from AI')), 'ok', 'it adds a customer note in its own company');
reset role;
select is((select via from public.activity_log where tenant_id = :tenant_a and record_type = 'customer_notes'
           order by created_at desc limit 1), 'ai_connector', 'the note is marked via AI connector');
select set_config('request.jwt.claims', '', true);

-- Through the same server door as the screens.
select is(pg_temp.try(format('select public.jobs_action(%L, %L, %L, %L)', (select session_id from tok where who = 'owner'),
          '198.51.100.43', 'create_first_entry', jsonb_build_object('entry',
            jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd),
                               'mobile', '9811100991', 'customer_name', 'AI Person', 'order_source', 'phone',
                               'needs_text', 'Booked by the assistant',
                               'new_address', jsonb_build_object('address_text', '9 AI Road', 'pin_code', '682020'))))),
  'ok', 'it makes a first entry through the screens'' own door');
select is((select l.via from public.activity_log l join public.jobs j on j.id = l.record_id
           join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100991' and l.record_type = 'jobs' limit 1), 'ai_connector',
  'the new order is marked via AI connector in the activity log');
select isnt(pg_temp.try(format('select public.jobs_action(%L, null, %L, %L)', (select session_id from tok where who = 'owner'),
          'cancel_job', jsonb_build_object('job_id', (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
                                                       where c.mobile = '+919811100991' limit 1), 'reason', 'customer_cancelled'))),
  'ok', 'it cannot cancel an order');
select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select session_id from tok where who = 'owner'),
          'set_on', '{"on": false}')), 'not_allowed', 'it cannot touch the AI connector switch');
select pg_temp.act_as((select session_id from tok where who = 'owner'), :a_owner);
select is(pg_temp.try(format('update public.role_permissions set is_granted = true where tenant_id = %L', :tenant_a)),
  'not_allowed', 'it cannot change role permissions');
select set_config('request.jwt.claims', '', true);

-- The Owner's assistant is not the Owner (review B1): every rule that asks "is this the Owner?"
-- directly refuses it too. Made ready as the database owner first.
update public.branches set in_charge_staff_id = :a_owner, is_in_charge_cash_receiver = true
where id = :a_branch_child;
insert into public.vehicles (id, tenant_id, name, vehicle_number)
values ('d1f90000-0000-4000-8000-000000000001', :tenant_a, 'Test van', 'KL07 ZZ 9876');
create temp table before_b1 as
select (select external_driver_cash_limit_amount from public.tenant_settings where tenant_id = :tenant_a) as cash_limit,
       (select legal_name from public.tenants where id = :tenant_a) as legal_name;
grant select on before_b1 to authenticated;
select pg_temp.act_as((select session_id from tok where who = 'owner'), :a_owner);
select ok(not app.is_owner() and app.is_owner_person() and app.permission_scope('jobs.view_queue') = 'full',
  'for the Owner''s assistant "is Owner" is false; allow-listed keys still give it full scope');
select is(public.dashboard_access(), null, 'it cannot read the Owner''s dashboard access screen');
select is(public.money_desk_statement(current_date), null,
  'nor a cash desk statement, even when the Owner is a branch''s in-charge cash receiver');
set local role authenticated;
update public.tenant_settings set external_driver_cash_limit_amount = 999999 where tenant_id = :tenant_a;
update public.branches set name = 'Renamed by AI' where tenant_id = :tenant_a;
update public.tenants set legal_name = 'Renamed by AI' where id = :tenant_a;
update public.vehicles set name = 'Renamed by AI' where tenant_id = :tenant_a;
reset role;
select set_config('request.jwt.claims', '', true);
select is((select external_driver_cash_limit_amount from public.tenant_settings where tenant_id = :tenant_a),
  (select cash_limit from before_b1), 'it cannot change company settings');
select is((select count(*)::int from public.branches where name = 'Renamed by AI'), 0, 'nor branches');
select is((select legal_name from public.tenants where id = :tenant_a), (select legal_name from before_b1),
  'nor the company record');
select is((select count(*)::int from public.vehicles where name = 'Renamed by AI'), 0, 'nor vehicles');
select is(pg_temp.try(format('select public.jobs_action(%L, null, %L, %L)', (select session_id from tok where who = 'owner'),
          'save_job_settings', jsonb_build_object('auto_cancel_at', '04:00', 'is_completion_assigned_only', true))),
  'not_allowed', 'nor the job rules, through the screens'' own door');

-- It never completes or cancels an order (DL-1013), whatever the door.
select isnt(pg_temp.try(format('select public.jobs_action(%L, null, %L, %L)', (select session_id from tok where who = 'owner'),
          'move_job_stage', jsonb_build_object(
            'job_id', (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
                       where c.mobile = '+919811100991' limit 1),
            'stage_id', (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'completed')))),
  'ok', 'it cannot move an order to Completed');
select pg_temp.act_as((select session_id from tok where who = 'owner'), :a_owner);
select is(pg_temp.try(format('update public.jobs set completed_at = now() where id = %L',
          (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100991' limit 1))),
  'ai_cannot_close', 'and the database refuses a completion from an assistant''s session on any path');
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- the other company
select pg_temp.act_as((select b_owner from s), :b_owner);
select is(public.ai_connections(), '[]'::jsonb, 'the other company''s Owner sees none of these connections');
select set_config('request.jwt.claims', '', true);
select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select b_owner from s), 'disconnect',
          jsonb_build_object('grant_id', (select grant_id from tok where who = 'owner')))),
  'not_found', 'and cannot disconnect them');
select pg_temp.act_as((select owner from s), :a_owner);
select is(jsonb_array_length(public.ai_connections()), 1, 'the Owner sees the connection in Settings');
select is(public.ai_connections() -> 0 ->> 'returns_to', 'assistant.test.invalid',
  'with where the assistant returns, beside the name it chose');
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- expiry, refresh, reuse
update app_auth.ai_tokens set expires_at = now() - interval '1 second'
where token_hash = app.auth_hash_token((select access from tok where who = 'owner'));
select is(public.ai_use_token((select access from tok where who = 'owner'), null) ->> 'outcome', 'invalid_token',
  'an expired access token is refused');
select is(public.ai_begin_refresh((select refresh from tok where who = 'owner'), 'hdc_someone_else_entirely_000') ->> 'outcome',
  'invalid_grant', 'a refresh token works only for its own assistant');
select is(public.ai_begin_refresh((select refresh from tok where who = 'owner'), (select id from cl)) ->> 'outcome', 'ok',
  'the refresh token renews the connection once');
select is(public.ai_begin_refresh((select refresh from tok where who = 'owner'), (select id from cl)) ->> 'outcome',
  'invalid_grant', 'and is then used up');
update app_auth.ai_tokens set used_at = now() - interval '1 minute'
where token_hash = app.auth_hash_token((select refresh from tok where who = 'owner'));
select is(public.ai_begin_refresh((select refresh from tok where who = 'owner'), (select id from cl)) ->> 'outcome',
  'invalid_grant', 'using it again later is refused');
select ok((select revoked_reason = 'refresh_reused' from app_auth.ai_grants where id = (select grant_id from tok where who = 'owner')),
  'and ends the connection, since the token may have been copied');

-- ---------------------------------------------------------------- limits (review S1, S4)
select ok(pg_temp.connect('busy', :a_owner, (select id from cl)) is not null, 'a connection for the limits');
select is(public.ai_use_token((select access from tok where who = 'busy'), null, 21, 0) ->> 'outcome',
  'invalid_request', 'a request cannot claim more than 20 calls');
select is((select string_agg(public.ai_use_token((select access from tok where who = 'busy'), null, 20, 0) ->> 'outcome', ',')
           from generate_series(1, 4)), 'ok,ok,ok,rate_limited',
  'each message of a batch counts: three batches of 20 fill the minute, the fourth is refused');
select ok(pg_temp.connect('writer', :a_owner, (select id from cl)) is not null, 'another connection');
select is((select string_agg(public.ai_use_token((select access from tok where who = 'writer'), null, 1, 1) ->> 'outcome', ',')
           from generate_series(1, 11)), 'ok,ok,ok,ok,ok,ok,ok,ok,ok,ok,rate_limited',
  'at most 10 changes a minute');

-- ---------------------------------------------------------------- a sign-in code used twice (review S6)
create temp table c3 as
select public.ai_authorize((select owner from s), null, (select id from cl), :uri, app.ai_pkce_s256(:verifier)) ->> 'code' as code;
select set_config('request.jwt.claims', '', true);
create temp table g3 as
select (public.ai_redeem_code((select code from c3), (select id from cl), :uri, :verifier) ->> 'grant_id')::uuid as id;
select is(public.ai_redeem_code((select code from c3), (select id from cl), :uri, :verifier) ->> 'outcome',
  'invalid_grant', 'a code used a second time is refused');
select is((select revoked_reason from app_auth.ai_grants where id = (select id from g3)), 'code_reused',
  'and the connection made with it ends, since the code has probably leaked');

-- ---------------------------------------------------------------- disconnect, permission, switch off
select ok(pg_temp.connect('owner2', :a_owner, (select id from cl)) is not null, 'the Owner connects again');
select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select owner from s), 'disconnect',
          jsonb_build_object('grant_id', (select grant_id from tok where who = 'owner2')))), 'ok', 'and disconnects it in Settings');
select is(public.ai_use_token((select access from tok where who = 'owner2'), null) ->> 'outcome', 'invalid_token',
  'its token stops working at once');
select pg_temp.act_as((select session_id from tok where who = 'owner2'), :a_owner);
set local role authenticated;
select is((select count(*)::int from public.customers), 0,
  'and its session reads nothing any more, even with a still-valid sign-in token');
reset role;
select set_config('request.jwt.claims', '', true);

-- A manager given the permission through a copied role connects; taking the permission away stops it.
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e10000-0000-4000-8000-0000000000a1', :tenant_a, 'Manager with AI', r.id
from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.id = :a_manager;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, 'd1e10000-0000-4000-8000-0000000000a1', rp.permission_key, rp.scope
from public.staff_profiles sp join public.role_permissions rp on rp.role_id = sp.role_id
where sp.id = :a_manager and rp.is_granted;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
values (:tenant_a, 'd1e10000-0000-4000-8000-0000000000a1', 'access.use_ai_connector', 'full');
update public.staff_profiles set role_id = 'd1e10000-0000-4000-8000-0000000000a1' where id = :a_manager;
select ok(pg_temp.connect('manager', :a_manager, (select id from cl)) is not null,
  'a role given "Connect an AI assistant" connects');
update public.role_permissions set is_granted = false
where role_id = 'd1e10000-0000-4000-8000-0000000000a1' and permission_key = 'access.use_ai_connector';
select is(public.ai_use_token((select access from tok where who = 'manager'), null) ->> 'outcome', 'invalid_token',
  'taking the permission away stops the assistant at once');

-- Sign out everywhere, lock, password change and disable end the assistant too (card TC-P3M20-02).
update public.role_permissions set is_granted = true
where role_id = 'd1e10000-0000-4000-8000-0000000000a1' and permission_key = 'access.use_ai_connector';
select ok(pg_temp.connect('m1', :a_manager, (select id from cl)) is not null, 'the manager connects again');
create temp table so as select pg_temp.act(:a_owner, 'sign_out_everywhere', :a_manager) as r;
select set_config('request.jwt.claims', '', true);
select is(public.ai_use_token((select access from tok where who = 'm1'), null) ->> 'outcome', 'invalid_token',
  '"Sign out everywhere" ends the assistant''s connection');
select ok(pg_temp.connect('m2', :a_manager, (select id from cl)) is not null, 'connects again');
select app.auth_revoke_sessions(:a_manager, 'locked');
select is(public.ai_use_token((select access from tok where who = 'm2'), null) ->> 'outcome', 'invalid_token',
  'a locked account ends it (the lock''s own session ending)');
select ok(pg_temp.connect('m3', :a_manager, (select id from cl)) is not null, 'connects again');
select app.auth_revoke_sessions(:a_manager, 'password_changed');
select is(public.ai_use_token((select access from tok where who = 'm3'), null) ->> 'outcome', 'invalid_token',
  'a password change ends it');
select ok(pg_temp.connect('m4', :a_manager, (select id from cl)) is not null, 'connects again');
create temp table dis as select pg_temp.act(:a_owner, 'disable', :a_manager, 'Left the company') as r;
select set_config('request.jwt.claims', '', true);
select is((select r from dis), 'ok', 'the Owner disables the manager');
select is(public.ai_use_token((select access from tok where who = 'm4'), null) ->> 'outcome', 'invalid_token',
  'a disabled account ends it');

select ok(pg_temp.connect('owner3', :a_owner, (select id from cl)) is not null, 'the Owner connects once more');
select is(pg_temp.try(format('select public.ai_connector_action(%L, null, %L, %L)', (select owner from s),
          'set_on', '{"on": false}')), 'ok', 'the Owner turns the switch off');
select ok((select bool_and(revoked_at is not null) from app_auth.ai_grants where tenant_id = :tenant_a),
  'which disconnects every assistant of the company');

select * from finish();
rollback;
