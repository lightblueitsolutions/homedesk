-- AI Assistant (standard 6.1 §22, DL-3900 to DL-3912): the three switches and their defaults,
-- connecting through Supabase's OAuth server, the gate on every statement, every way a connection
-- ends (each stops the token at once), "via AI assistant (X)" on the audit trail, AI Activity
-- (one's own against everyone's), two connections, and that nothing reaches another company.
begin;
\ir _fixtures.psql

select plan(85);

\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set claude '''c1a00000-0000-4000-8000-000000000001'''
\set chatgpt '''c1a00000-0000-4000-8000-000000000002'''
\set gone_app '''c1a00000-0000-4000-8000-000000000003'''

-- Two AI apps registered with Supabase's OAuth server (dynamic registration), and one removed.
insert into auth.oauth_clients (id, registration_type, redirect_uris, grant_types, client_name, client_type,
                                token_endpoint_auth_method, deleted_at) values
  (:claude, 'dynamic', 'https://claude.test.invalid/cb', 'authorization_code,refresh_token', 'Claude', 'public', 'none', null),
  (:chatgpt, 'dynamic', 'https://chatgpt.test.invalid/cb', 'authorization_code,refresh_token', 'ChatGPT', 'public', 'none', null),
  (:gone_app, 'dynamic', 'https://gone.test.invalid/cb', 'authorization_code', 'Gone', 'public', 'none', now());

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

-- Runs one statement as a person in their browser (a live HomeDesk session); returns its answer.
create function pg_temp.browser(p_user uuid, p_sql text) returns jsonb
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

-- Same, returning 'ok' or the refusal.
create function pg_temp.browser_try(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := pg_temp.try(p_sql);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- Connects an AI app for a person as the connect page and Supabase do: the page records the
-- connection, then Supabase approves (consent) and issues the app its own session.
create temp table ai_session (who text primary key, user_id uuid, client_id uuid, session_id uuid);
create function pg_temp.connect(p_who text, p_user uuid, p_client uuid) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  v := pg_temp.browser(p_user, format('select public.ai_connection_open(%L::uuid, true)', p_client));
  if (v ->> 'ok')::boolean then
    insert into auth.oauth_consents (id, user_id, client_id, scopes) values (gen_random_uuid(), p_user, p_client, 'email')
      on conflict (user_id, client_id) do update set revoked_at = null, granted_at = now();
    insert into auth.sessions (id, user_id, oauth_client_id, created_at) values (v_session, p_user, p_client, now());
    insert into ai_session values (p_who, p_user, p_client, v_session)
      on conflict (who) do update set session_id = excluded.session_id, client_id = excluded.client_id;
  end if;
  return v;
end;
$$;

-- Runs one statement through an AI app's token (sub, session_id, client_id), as authenticated.
create function pg_temp.ai(p_who text, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb; s record;
begin
  select * into s from ai_session where who = p_who;
  perform set_config('request.jwt.claims',
    json_build_object('sub', s.user_id, 'role', 'authenticated', 'session_id', s.session_id, 'client_id', s.client_id)::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create function pg_temp.ai_try(p_who text, p_sql text) returns text
language plpgsql as $$
declare v text; s record;
begin
  select * into s from ai_session where who = p_who;
  perform set_config('request.jwt.claims',
    json_build_object('sub', s.user_id, 'role', 'authenticated', 'session_id', s.session_id, 'client_id', s.client_id)::text, true);
  perform set_config('role', 'authenticated', true);
  v := pg_temp.try(p_sql);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- Who the database thinks an AI token is (null when the gate refuses it).
create function pg_temp.ai_staff(p_who text) returns uuid
language sql as $$ select (pg_temp.ai(p_who, 'select to_jsonb(app.current_staff_id())') #>> '{}')::uuid $$;

-- True when one of the person's connections to that app ended for this reason (one transaction:
-- every row has the same time, so the reason is looked up rather than the latest row).
create function pg_temp.ended(p_who text, p_reason text) returns boolean
language sql as $$
  select exists (select 1 from app_auth.ai_connections c join ai_session s on s.user_id = c.user_id and s.client_id = c.client_id
                 where s.who = p_who and c.ended_reason = p_reason)
$$;

-- ======================================================================== the November design is gone
select ok(to_regprocedure('public.ai_use_token(text, inet, integer, integer)') is null
          and to_regprocedure('public.ai_connector_action(uuid, inet, text, jsonb)') is null
          and to_regprocedure('app.ai_connector_allows(text)') is null,
  'the home-made OAuth doors and the fixed allow-list are removed');
select is((select count(*)::int from app_auth.ai_grants where revoked_at is null), 0, 'no November connection is live');

-- ======================================================================== defaults (§22.4 to §22.6)
select is((select count(*)::int from public.tenant_settings where is_ai_connector_on), 0,
  'every company starts with AI assistant access Off');
select ok((select bool_and(ai_assistant) from public.roles where is_built_in and base_key = 'owner')
          and not (select bool_or(ai_assistant) from public.roles where not (is_built_in and base_key = 'owner')),
  'only the Owner role may connect by default');
insert into public.roles (id, tenant_id, name, ai_assistant) values ('d1e90000-0000-4000-8000-000000000001', :tenant_a, 'AI test role', true);
select is((select ai_assistant from public.roles where id = 'd1e90000-0000-4000-8000-000000000001'), false,
  'a new role starts at No, whatever it was created with');
select ok((select bool_and(ai_access_on) from public.staff_profiles), 'every person''s own AI access starts On');
select is((select count(*)::int from public.permission_keys where key in ('ai_assistant.view', 'ai_assistant.manage')), 2,
  'the AI Assistant screen has its view and manage keys');
select is((select count(*)::int from public.permission_keys where key = 'access.use_ai_connector'), 0,
  'the November permission is gone');
select ok(app.request_key_rpc_functions() @> array['set_ai_assistant_access', 'set_role_ai_assistant', 'set_my_ai_access', 'ai_disconnect'],
  'the screens'' changes take one-time keys');

-- ======================================================================== refusals (§22.2 item 6)
select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'reason', 'tenant_off', 'company switch Off: refused');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and action = 'ai_assistant.connection.refused'
                  and new_values ->> 'reason' = 'tenant_off' and created_by = :a_owner),
  'the refusal is in the person''s AI Activity');
select is(pg_temp.browser_try(:a_manager, 'select public.set_ai_assistant_access(true)'), 'not_allowed',
  'only someone with ai_assistant.manage switches the company on');
select is(pg_temp.browser(:a_owner, 'select public.set_ai_assistant_access(true)') ->> 'ok', 'true', 'the Owner switches it On');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'tenant_settings'
                  and new_values ? 'is_ai_connector_on'),
  'the switch change is on the audit trail');
select is(pg_temp.connect('reception', :a_reception, :claude) ->> 'reason', 'role_off', 'a role without AI access: refused');
select is(pg_temp.browser(:super_admin, format('select public.ai_connection_open(%L::uuid, true)', :claude)) ->> 'reason', 'product_staff',
  'HomeDesk''s own staff never connect');
select is(pg_temp.connect('gone', :a_owner, :gone_app) ->> 'reason', 'unknown_app', 'an AI app Supabase no longer holds: refused');
select is(pg_temp.connect('b_owner', :b_owner, :claude) ->> 'reason', 'tenant_off', 'company B keeps its own switch (Off)');

-- ======================================================================== connecting and the gate
select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'ok', 'true', 'the Owner connects Claude');
select is((select client_name from app_auth.ai_connections where user_id = :a_owner and ended_at is null), 'Claude',
  'the connection keeps the app''s registered name');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and action = 'ai_assistant.connection.connected'
                  and created_by = :a_owner and new_values ->> 'ai_app' = 'Claude'),
  'connecting is in AI Activity');
select is(pg_temp.ai_staff('owner'), :a_owner::uuid, 'the AI token acts as the person');
select ok((pg_temp.ai('owner', 'select to_jsonb(count(*)) from public.customers') #>> '{}')::int > 0,
  'it reads what the person can read');
select is((pg_temp.ai('owner', format('select to_jsonb(count(*)) from public.customers where tenant_id = %L', :tenant_b)) #>> '{}')::int, 0,
  'company A''s AI never reads company B');
select is(pg_temp.ai('owner', 'select to_jsonb(app.is_owner())'), 'false'::jsonb,
  'an AI is never "the Owner" for the Owner-only company rules');
select is(pg_temp.ai('owner', 'select to_jsonb(app.permission_scope(''customers.view''))'),
          pg_temp.browser(:a_owner, 'select to_jsonb(app.permission_scope(''customers.view''))'),
  'it gets the role''s own permissions, not a fixed list');

-- The AI's answers follow the company's "Hide phone numbers" switch (DL-5247), so it must read it.
select is(pg_temp.ai('owner', 'select to_jsonb(array_agg(mask_phones)) from public.tenant_settings'), '[false]'::jsonb,
  'it reads its own company''s phone hiding switch, and only that one');

-- A token whose Supabase session was issued to another app, or no longer exists, is refused.
insert into ai_session values ('forged', :a_owner, :chatgpt, (select session_id from ai_session where who = 'owner'));
select is(pg_temp.ai_staff('forged'), null, 'a token naming another AI app is refused');
insert into ai_session values ('no_session', :a_owner, :claude, gen_random_uuid());
select is(pg_temp.ai_staff('no_session'), null, 'a token whose Supabase session is gone is refused');

-- What it writes is marked with the AI app's name (§22.7).
select is(pg_temp.ai('owner', format($q$select to_jsonb(public.keyed_write('customer_notes', 'insert', null,
            jsonb_build_object('tenant_id', %L, 'customer_id', %L, 'body', 'Called through Claude'), gen_random_uuid()::text) ? 'id')$q$,
            :tenant_a, :a_customer)), 'true'::jsonb, 'the AI adds a customer note as the person');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'customer_notes'
                  and via = 'ai_connector' and ai_app = 'Claude' and created_by = :a_owner),
  'the audit row reads via AI assistant (Claude), under the person''s name');
select ok(not exists (select 1 from public.activity_log where via is null and ai_app is not null),
  'only AI rows carry an AI app');

-- The AI never changes AI access, or connects another AI.
select is(pg_temp.ai_try('owner', 'select public.set_my_ai_access(false)'), 'not_through_ai', 'the AI cannot switch off My AI access');
select is(pg_temp.ai_try('owner', 'select public.set_ai_assistant_access(false)'), 'not_through_ai', 'nor the company switch');
select is(pg_temp.ai_try('owner', format('select public.set_role_ai_assistant(%L, true)', 'd1e90000-0000-4000-8000-000000000001')),
  'not_through_ai', 'nor a role''s AI setting');
select is(pg_temp.ai_try('owner', format('select public.ai_connection_open(%L::uuid, true)', :chatgpt)), 'not_through_ai',
  'nor connect another AI');
select is(pg_temp.ai_try('owner', 'select public.ai_activity()'), 'not_through_ai', 'AI Activity is not shared with the AI');
select is(pg_temp.browser_try(:a_owner, format('update public.tenant_settings set is_ai_connector_on = false where tenant_id = %L', :tenant_a)),
  'not_allowed', 'the switches change only through their own screens');
select is(pg_temp.browser_try(:a_owner, format('update public.staff_profiles set ai_access_on = false where id = %L', :a_field1)),
  'not_allowed', 'not even the Owner changes someone''s My AI access');

-- Tool calls: logged, and limited to 60 a minute per person.
select is(pg_temp.ai_try('owner', $$select public.ai_tool_log('get_order', 'Viewed order PD-1', false, 'done', 'jobs', null, '/jobs/x')$$), 'ok',
  'a tool call is written to AI Activity');
select is(pg_temp.ai_try('owner', 'select public.ai_tool_begin()'), 'ok', 'a tool call goes through the gate');
select ok((select last_used_at is not null from app_auth.ai_connections where user_id = :a_owner and ended_at is null),
  'and marks the connection as used');
select is((select string_agg(distinct x, ',') from (
            select pg_temp.ai_try('owner', 'select public.ai_tool_begin()') x from generate_series(1, 59)) t), 'ok',
  'up to 60 calls a minute go through');
select is(pg_temp.ai_try('owner', 'select public.ai_tool_begin()'), 'ai_rate_limited', 'the next one waits a minute');
delete from app_auth.ai_rate;

-- ======================================================================== two connections, two cards (§22.6 item 4)
select is(pg_temp.connect('owner_gpt', :a_owner, :chatgpt) ->> 'ok', 'true', 'the Owner also connects ChatGPT');
select is(jsonb_array_length(pg_temp.browser(:a_owner, 'select public.my_ai_state()') -> 'connections'), 2,
  'two connections show as two cards');
select ok(pg_temp.browser(:a_owner, 'select public.my_ai_state()') -> 'connections' -> 0 ? 'actions_7d',
  'each card counts its actions in the last 7 days');
select is(pg_temp.browser(:a_owner, 'select to_jsonb(public.my_ai_menu())'), 'true'::jsonb, 'the user menu shows AI Assistant');
select is(pg_temp.browser(:a_reception, 'select to_jsonb(public.my_ai_menu())'), 'false'::jsonb, 'not to a role without AI access');
select is(pg_temp.browser(:a_owner, 'select public.my_access() -> ''ai_menu'''), 'true'::jsonb, 'my_access gives the same menu answer');
select is(pg_temp.browser(:a_reception, 'select public.my_access() -> ''ai_menu'''), 'false'::jsonb, 'my_access gives the same menu answer, role without AI access');

-- ======================================================================== every way a connection ends (each stops the token now)
select is(pg_temp.browser(:a_owner, format('select public.ai_disconnect(%L::uuid)',
            (select id from app_auth.ai_connections where user_id = :a_owner and client_id = :chatgpt and ended_at is null))) ->> 'ended', '1',
  'Disconnect on one card');
select is(pg_temp.ai_staff('owner_gpt'), null, '... ChatGPT''s token stops at once');
select is(pg_temp.ai_staff('owner'), :a_owner::uuid, '... Claude keeps working');
select ok(not exists (select 1 from auth.sessions where user_id = :a_owner and oauth_client_id = :chatgpt)
          and not exists (select 1 from auth.oauth_consents where user_id = :a_owner and client_id = :chatgpt and revoked_at is null),
  '... and Supabase can no longer refresh it');

select is(pg_temp.browser(:a_owner, 'select public.set_my_ai_access(false)') ->> 'ok', 'true', 'My AI access Off');
select is(pg_temp.ai_staff('owner'), null, '... stops the token');
select ok(pg_temp.ended('owner', 'own_switch'), '... recorded as switched off by the person');
select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'reason', 'user_off', '... and refuses a new connection');
select is(pg_temp.browser(:a_owner, 'select public.set_my_ai_access(true)') ->> 'ok', 'true', 'switched back On');
select is(pg_temp.ai_staff('owner'), null, '... the old connection does not come back');

select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'ok', 'true', 'connected again');
select is(pg_temp.browser(:a_owner, format('select public.set_role_ai_assistant(%L, false)',
            (select role_id from public.staff_profiles where id = :a_owner))) ->> 'ok', 'true', 'the Owner role set to No');
select is(pg_temp.ai_staff('owner'), null, '... stops the token');
select ok(pg_temp.ended('owner', 'role_off'), '... recorded as the role');
select is(pg_temp.browser(:a_owner, format('select public.set_role_ai_assistant(%L, true)',
            (select role_id from public.staff_profiles where id = :a_owner))) ->> 'ok', 'true', 'and back to Yes');

-- A Branch Manager's role allowed, so two people have AI Activity.
select is(pg_temp.browser(:a_owner, format('select public.set_role_ai_assistant(%L, true)',
            (select role_id from public.staff_profiles where id = :a_manager))) ->> 'ok', 'true', 'the Owner allows the Branch Manager role');
select is(pg_temp.browser_try(:a_manager, format('select public.set_role_ai_assistant(%L, true)',
            (select role_id from public.staff_profiles where id = :a_reception))), 'not_allowed', 'only the Owner changes a role''s AI setting');
select is(pg_temp.connect('manager', :a_manager, :claude) ->> 'ok', 'true', 'the manager connects Claude');
select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'ok', 'true', 'the Owner connects again');
select is(pg_temp.ai_try('manager', $$select public.ai_tool_log('today_board', 'Viewed today''s board', false, 'done')$$), 'ok',
  'the manager''s AI uses a tool');

-- ======================================================================== AI Activity: own against all (§22.6 item 5, §22.7)
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.browser(:a_manager, 'select public.ai_activity()')) r
                      where (r ->> 'staff_id')::uuid <> :a_manager::uuid)
          and jsonb_array_length(pg_temp.browser(:a_manager, 'select public.ai_activity()')) > 0,
  'each person sees only their own AI Activity');
select is(pg_temp.browser_try(:a_manager, 'select public.ai_activity(true)'), 'not_allowed',
  'everyone''s AI Activity needs ai_assistant.view');
select ok((select count(distinct r ->> 'staff_id') from jsonb_array_elements(pg_temp.browser(:a_owner, 'select public.ai_activity(true)')) r) >= 2,
  'the Owner sees every person''s AI Activity on one page');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.browser(:a_owner,
            format('select public.ai_activity(true, %L::uuid)', :a_manager))) r where (r ->> 'staff_id')::uuid <> :a_manager::uuid),
  '... and one person at a time');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.browser(:b_owner, 'select public.ai_activity(true)')) r
                      where (r ->> 'staff_id')::uuid in (:a_owner, :a_manager)),
  'company B sees none of company A''s AI Activity');
select is(jsonb_array_length(pg_temp.browser(:b_owner, 'select public.ai_assistant_settings()') -> 'connections'), 0,
  'nor its connections');

-- ======================================================================== people, sign-out and the company switch
update public.staff_profiles set status = 'locked' where id = :a_manager;
select is(pg_temp.ai_staff('manager'), null, 'a locked account''s AI stops at once');
update public.staff_profiles set status = 'active' where id = :a_manager;

update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out_everywhere'
where staff_id = :a_owner and revoked_at is null;
select is(pg_temp.ai_staff('owner'), null, 'Sign out everywhere ends the person''s AI connections too');

select is(pg_temp.connect('owner', :a_owner, :claude) ->> 'ok', 'true', 'connected once more');
select is(pg_temp.browser(:a_owner, 'select public.set_ai_assistant_access(false)') ->> 'ok', 'true', 'the company switch Off');
select is(pg_temp.ai_staff('owner'), null, '... stops every AI token in the company');
select is((select count(*)::int from app_auth.ai_connections where tenant_id = :tenant_a and ended_at is null), 0,
  '... and ends every connection');
select is(pg_temp.browser(:a_owner, 'select public.set_ai_assistant_access(true)') ->> 'ok', 'true', 'switched back On');
select is(pg_temp.ai_staff('owner'), null, '... no connection comes back');

select * from finish();
rollback;
