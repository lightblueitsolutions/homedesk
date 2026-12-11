-- Standard 1.3 (step 10): every save carries a one-time key; the same key again returns the first
-- answer and saves nothing (DL-2400 to DL-2412, cards TC-P9M10-01..04).
begin;
\ir _fixtures.psql

select plan(63);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set k1 '''7e570000-0000-4000-8000-000000000001'''
\set k2 '''7e570000-0000-4000-8000-000000000002'''
\set k3 '''7e570000-0000-4000-8000-000000000003'''
\set k4 '''7e570000-0000-4000-8000-000000000004'''
\set k5 '''7e570000-0000-4000-8000-000000000005'''
\set k6 '''7e570000-0000-4000-8000-000000000006'''
\set k7 '''7e570000-0000-4000-8000-000000000007'''
\set k8 '''7e570000-0000-4000-8000-000000000008'''
\set k9 '''7e570000-0000-4000-8000-000000000009'''
\set k10 '''7e570000-0000-4000-8000-000000000010'''

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:b_owner) as b_owner;
grant select on s to authenticated, service_role;
select set_config('request.jwt.claims', '', true);

-- The server door, as the server calls it: the answer, or the refusal key (HINT), else the code.
create function pg_temp.keyed(p_session uuid, p_door text, p_action text, p_args jsonb, p_key text)
returns jsonb language plpgsql as $$
declare v jsonb; v_hint text; v_state text;
begin
  perform set_config('role', 'service_role', true);
  v := public.keyed_action(p_door, p_session, '198.51.100.70', p_action, p_args, p_key);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v;
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('role', 'none', true);
  return to_jsonb(case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end);
end;
$$;

-- As the signed-in person (database API role).
create function pg_temp.as_person(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb; v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('role', 'none', true);
  return to_jsonb(case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end);
end;
$$;

create function pg_temp.entry(p_mobile text) returns jsonb language sql as $$
  select jsonb_build_object('entry', jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
    'mobile', p_mobile, 'customer_name', 'Key Person', 'order_source', 'phone', 'needs_text', 'Key request',
    'new_address', jsonb_build_object('address_text', '1 Key Road', 'pin_code', '682020')))
$$;

create function pg_temp.jobs_for(p_mobile text) returns bigint language sql as $$
  select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = app.normalise_phone(p_mobile, '+91')
$$;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------
select ok(not has_function_privilege('authenticated', 'public.keyed_action(text, uuid, inet, text, jsonb, text)', 'execute'),
  'signed-in users cannot call the keyed server door');
select ok(has_function_privilege('service_role', 'public.keyed_action(text, uuid, inet, text, jsonb, text)', 'execute'),
  'the server can');
select ok(not has_function_privilege('anon', 'public.keyed_write(text, text, uuid, jsonb, text)', 'execute')
          and not has_function_privilege('anon', 'public.keyed_rpc(text, jsonb, text)', 'execute'),
  'signed-out visitors cannot save anything');
select ok(not has_table_privilege('authenticated', 'public.request_keys', 'insert')
          and not has_table_privilege('authenticated', 'public.request_keys', 'update')
          and not has_table_privilege('authenticated', 'public.request_keys', 'delete'),
  'signed-in users cannot write the key record directly');

-- ---------------------------------------------------------------------------
-- Module doors: the same key twice saves once and returns the first answer
-- ---------------------------------------------------------------------------
create temp table first_answer as
select pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100401'), :k1) as v;
select ok((select v ->> 'ok' from first_answer) = 'true', 'a first entry with a one-time key');
select is(pg_temp.jobs_for('9811100401'), 1::bigint, 'one job saved');
select is(pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100401'), :k1),
  app.request_key_keep((select v from first_answer)), 'the same key again returns the first answer''s record numbers and states');
select ok(pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100401'), :k1)
          @> app.request_key_keep((select v from first_answer))
          and app.request_key_keep((select v from first_answer)) <> '{}'::jsonb,
  'which is not empty');
select ok((select result::text from public.request_keys where request_key = :k1) not like '%9811100401%',
  'the key record keeps no mobile number or other personal detail');
select is(pg_temp.jobs_for('9811100401'), 1::bigint, 'and saves nothing (a double tap or a retry makes no second job)');
select is((select count(*) from public.request_keys where request_key = :k1), 1::bigint, 'one key record');
select is((select scope from public.request_keys where request_key = :k1), 'jobs_action:create_first_entry',
  'the record names the door and the action');

select is(pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100402'), :k2)
            ->> 'ok', 'true', 'a new key is a new save');
select is(pg_temp.jobs_for('9811100402'), 1::bigint, 'that saves its own job');

select is(pg_temp.keyed((select manager from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100401'), :k1),
  '"request_key_used"', 'a key used by someone else is refused');
select is(pg_temp.keyed((select reception from s), 'jobs_action', 'confirm_pending_lead', '{}', :k1),
  '"request_key_used"', 'a key used for a different save is refused');
select is(pg_temp.keyed((select reception from s), 'leads_action', 'create_first_entry', '{}', :k1),
  '"request_key_used"', 'and for a different door');

-- A refused save keeps no key, so the same tap can be tried again once the reason is fixed.
select is(pg_temp.keyed((select manager from s), 'jobs_action', 'save_job_settings',
  '{"auto_cancel_at": "04:15", "is_completion_assigned_only": true}', :k3), '"not_allowed"', 'a refused save');
select is((select count(*) from public.request_keys where request_key = :k3), 0::bigint, 'keeps no key record');
select is(pg_temp.keyed((select owner from s), 'jobs_action', 'save_job_settings',
  '{"auto_cancel_at": "04:15", "is_completion_assigned_only": false}', :k3) ->> 'ok', 'true',
  'the same key then works for the person who may do it');

select is(pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100403'), 'not-a-key'),
  '"request_key_invalid"', 'a missing or malformed key is refused');
select is(pg_temp.keyed((select reception from s), 'jobs_action', 'create_first_entry', pg_temp.entry('9811100403'), null),
  '"request_key_invalid"', 'a save without a key is refused');
select is(pg_temp.jobs_for('9811100403'), 0::bigint, 'and saves nothing');
select is(pg_temp.keyed((select reception from s), 'money_action', 'record_payment', '{}', :k4),
  '"value_invalid"', 'money and Pay Later doors keep their own per-row keys and are not run through this door');
select is(pg_temp.keyed((select reception from s), 'tenants', 'x', '{}', :k4), '"value_invalid"', 'nor anything else');
select is(pg_temp.keyed((select reception from s), 'jobs_action', 'x''; drop', '{}', :k4), '"value_invalid"',
  'an action name is plain letters only');

-- The older access door (staff sign-in actions) goes through the same rule.
select is(pg_temp.keyed((select owner from s), 'access_action', 'sign_out_everywhere',
  jsonb_build_object('staff_id', (select id from public.staff_profiles where user_id = :a_field2)), :k5) ->> 'ok', 'true',
  'a staff sign-in action with a key');
select is(pg_temp.keyed((select owner from s), 'access_action', 'sign_out_everywhere',
  jsonb_build_object('staff_id', (select id from public.staff_profiles where user_id = :a_field2)), :k5) ->> 'ok', 'true',
  'repeated: the first answer');
select is((select count(*) from public.request_keys where request_key = :k5), 1::bigint, 'one record');

-- What an answer may keep: numbers, states, dates and yes/no by name; never names, links or codes.
select is(app.request_key_keep('{"ok": true, "id": "x1", "job_number": "PD-1", "outcome": "saved", "is_vip": false,
  "name": "Asha", "mobile": "9811100401", "note": "gate code 12", "token": "t", "link_code": "c", "code": "123456",
  "url": "https://x", "reason": "r", "latitude": 9.9,
  "job": {"id": "x2", "customer_name": "Asha", "lines": [{"item_id": "x3", "text": "y"}]}, "ids": ["x4"]}'::jsonb),
  '{"ok": true, "id": "x1", "job_number": "PD-1", "outcome": "saved", "is_vip": false,
    "job": {"id": "x2", "lines": [{"item_id": "x3"}]}, "ids": ["x4"]}'::jsonb,
  'an answer is kept without names, mobiles, notes, links, codes, tokens or places');
select is(app.request_key_keep('"https://secret"'::jsonb), null, 'a bare text answer is not kept');
select is(app.request_key_keep('{"ok": true, "data": "7c9e0000-0000-4000-8000-000000000001"}'::jsonb),
  '{"ok": true, "data": "7c9e0000-0000-4000-8000-000000000001"}'::jsonb, 'a door''s bare answer keeps a record number');
select is(app.request_key_keep('{"ok": true, "data": "requested"}'::jsonb), '{"ok": true, "data": "requested"}'::jsonb,
  'and a state word, so a repeat shows what really happened');
select is(app.request_key_keep('{"ok": true, "data": "Asha Kumar 9811100401"}'::jsonb), '{"ok": true}'::jsonb,
  'but not other text');
select is(app.request_key_keep('{"whatsapp_number": "9811100401", "number": "9811100401", "job_number": "PD-1"}'::jsonb),
  '{"job_number": "PD-1"}'::jsonb, 'phone numbers are never kept, record numbers are');
select ok(not has_function_privilege('authenticated', 'app.request_key_keep(jsonb, text)', 'execute'),
  'only the database uses the answer filter');

-- A save whose answer carries a secret keeps no answer, and a repeat is refused, never handed out again.
select ok(app.request_key_secret_answer('access_action:link') and app.request_key_secret_answer('field_action:tracking_link')
          and app.request_key_secret_answer('memberships_action:share_wallet')
          and app.request_key_secret_answer('booking_action:save_link')
          and not app.request_key_secret_answer('jobs_action:create_first_entry'),
  'link and code answers are marked secret');
insert into public.request_keys (tenant_id, request_key, staff_id, scope, result)
values (:tenant_a, :k6, (select id from public.staff_profiles where user_id = :a_owner), 'access_action:link', null);
select is(pg_temp.keyed((select owner from s), 'access_action', 'link',
  jsonb_build_object('staff_id', (select id from public.staff_profiles where user_id = :a_field2)), :k6),
  '"request_key_used"', 'a repeated link request is refused, not answered with the link again');

-- Each company has its own keys: the same key value in company B is a different save.
select is(pg_temp.keyed((select b_owner from s), 'jobs_action', 'save_job_settings',
  '{"auto_cancel_at": "03:00", "is_completion_assigned_only": false}', :k1) ->> 'ok', 'true',
  'the same key in another company is its own save');
select is((select count(*) from public.request_keys where request_key = :k1), 2::bigint, 'one record in each company');

-- ---------------------------------------------------------------------------
-- Settings and customer tables (as the signed-in person)
-- ---------------------------------------------------------------------------
create temp table note_answer as
select pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'body', 'Key note'),
  :k7)) as v;
select ok((select v ->> 'id' from note_answer) is not null, 'a note saved with a key returns the new row');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'body', 'Key note'),
  :k7)), (select v from note_answer), 'the same key again returns the same row');
select is((select count(*) from public.customer_notes where body = 'Key note'), 1::bigint, 'one note saved');
select is((select result from public.request_keys where request_key = :k7),
  jsonb_build_object('id', (select v -> 'id' from note_answer)), 'the key record keeps only the row''s number, never the note');

select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''update'', %L, ''{"body": "Key note 2"}'', %L) -> ''body''',
  (select v ->> 'id' from note_answer), :k8)), '"Key note 2"', 'an update with a key returns the changed row');
select is(pg_temp.as_person(:b_owner, format(
  'select public.keyed_write(''customer_notes'', ''update'', %L, ''{"body": "Hacked"}'', %L)',
  (select v ->> 'id' from note_answer), :k9)), null, 'another company''s row is not found (row security applies)');
select is((select body from public.customer_notes where id = (select (v ->> 'id')::uuid from note_answer)), 'Key note 2',
  'and stays unchanged');
select is(pg_temp.as_person(:b_owner, format(
  'select public.keyed_write(''customer_notes'', ''update'', %L, ''{"body": "Hacked"}'', %L)',
  (select v ->> 'id' from note_answer), :k9)), null, 'a repeat of an update that found no row still finds none');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'body', 'Key note'),
  :k7)) ->> 'body', 'Key note 2', 'a repeat reads the row again as it is now');
select is(pg_temp.as_person(:b_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_b, 'customer_id', 'e2d00000-0000-4000-8000-000000000001', 'body', 'B note'),
  :k7)) ->> 'body', 'B note', 'the same key in company B is its own save');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'body', 'x',
                     'id', gen_random_uuid()), gen_random_uuid())), '"value_invalid"', 'a new row''s number is never chosen by the caller');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'body', 'x',
                     'created_by', gen_random_uuid()), gen_random_uuid())), '"value_invalid"', 'nor who made it');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customers'', ''update_all'', null, ''{"notes": "x"}'', %L)', gen_random_uuid())),
  '"value_invalid"', 'changing every row at once is only for workspaces');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''jobs'', ''update'', %L, ''{"needs_text": "x"}'', %L)',
  (select v ->> 'id' from note_answer), gen_random_uuid())), '"value_invalid"', 'only listed tables');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''update'', %L, ''{"tenant_id": "%s"}'', %L)',
  (select v ->> 'id' from note_answer), :tenant_b, gen_random_uuid())), '"value_invalid"', 'never the company of a row');
select is(pg_temp.as_person(:a_owner, format(
  'select public.keyed_write(''customer_notes'', ''update'', %L, ''{"body); drop table x; --": "y"}'', %L)',
  (select v ->> 'id' from note_answer), gen_random_uuid())), '"value_invalid"', 'only real column names');
select is(pg_temp.as_person(:a_field1, format(
  'select public.keyed_write(''flag_types'', ''insert'', null, %L, %L)',
  jsonb_build_object('tenant_id', :tenant_a, 'name', 'Key flag'), gen_random_uuid())), '"42501"',
  'the person''s own rights apply (field staff cannot add a flag type)');

-- ---------------------------------------------------------------------------
-- Listed functions (as the signed-in person)
-- ---------------------------------------------------------------------------
select is(pg_temp.as_person(:a_owner, format('select public.keyed_rpc(''set_my_rail_tone'', ''{"p_tone": "light"}'', %L)', :k10)),
  null, 'a personal choice with a key');
select is((select rail_tone from public.staff_profiles where user_id = :a_owner), 'light', 'is saved');
select is(pg_temp.as_person(:a_owner, format('select public.keyed_rpc(''set_my_rail_tone'', ''{"p_tone": "dark"}'', %L)', :k10)),
  null, 'the same key again answers as the first time');
select is((select rail_tone from public.staff_profiles where user_id = :a_owner), 'light', 'and changes nothing');
select is(pg_temp.as_person(:a_owner, format('select public.keyed_rpc(''set_my_rail_tone'', ''{"p_evil": "x"}'', %L)', gen_random_uuid())),
  '"value_invalid"', 'only the function''s own arguments');
select is(pg_temp.as_person(:a_owner, format('select public.keyed_rpc(''keyed_action'', ''{}'', %L)', gen_random_uuid())),
  '"value_invalid"', 'only listed functions');

select * from finish();
rollback;
