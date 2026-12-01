-- Customer location by link (Ibrahim, 23 Nov 2026; DL-1200 to DL-1214, cards TC-P2M8-01 to 06):
-- the one-time link, the customer's page (state, capture, guessing, replay, expiry, uses, switch),
-- first-entry links attached after saving, staff points (pasted map link, pin), the append-only
-- history, the address keeping a customer point, anonymise, the nightly clean-up, the Owner's
-- settings, rights, and two-company separation through the door and the page.
begin;
\ir _fixtures.psql

select no_plan();

\set ip '''198.51.100.81'''

create function pg_temp.session(p_user uuid) returns uuid
language plpgsql as $$
declare v uuid;
begin
  perform pg_temp.login_as(p_user);
  v := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

-- The door as the server calls it: 'ok' or the rule key, else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid := pg_temp.session(p_user);
begin
  perform public.locate_action(v_session, '198.51.100.81'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_session uuid := pg_temp.session(p_user);
begin
  return public.locate_action(v_session, '198.51.100.81'::inet, p_action, p_args) -> 'data';
end;
$$;

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.job(p_number text) returns public.jobs
language sql as $$ select * from public.jobs where job_number = p_number $$;
create function pg_temp.page(p_code text, p_ip text default '198.51.100.81') returns text
language sql as $$ select public.locate_page(p_code, p_ip::inet) ->> 'state' $$;
create function pg_temp.capture(p_code text, p_point jsonb, p_ip text default '198.51.100.81') returns text
language sql as $$ select public.locate_capture(p_code, p_ip::inet, p_point) ->> 'state' $$;
-- A first entry by p_user for the customer and address of PD-000001 (the orders a first-entry link
-- may be tied to are the ones that entry makes). Returns the new order's id.
create function pg_temp.pd_entry(p_user uuid, p_branch uuid) returns uuid
language sql as $$
  select (public.jobs_action(pg_temp.session(p_user), '198.51.100.81'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object('branch_id', p_branch, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
                       'mobile', (select c.mobile from public.customers c join public.jobs j on j.customer_id = c.id
                                  where j.job_number = 'PD-000001'),
                       'order_source', 'phone', 'needs_text', 'Location link entry', 'duplicate_reason', 'test',
                       'address_id', (select j.address_id from public.jobs j where j.job_number = 'PD-000001'))))
          -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid
$$;
create function pg_temp.addr(p_job text) returns public.customer_addresses
language sql as $$ select a.* from public.customer_addresses a join public.jobs j on j.address_id = a.id where j.job_number = p_job $$;

-- ======================================================================== rights
select ok(not has_function_privilege('authenticated', 'public.locate_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the door directly');
select ok(not has_function_privilege('anon', 'public.locate_page(text, inet)', 'execute'), 'the public cannot call the page function');
select ok(not has_function_privilege('anon', 'public.locate_capture(text, inet, jsonb)', 'execute'),
  'the public cannot call the capture function');
select ok(not has_function_privilege('authenticated', 'public.locate_capture(text, inet, jsonb)', 'execute'),
  'signed-in users cannot call the capture function');
select ok(not has_column_privilege('authenticated', 'public.location_requests', 'token_hash', 'select'),
  'nobody signed in can read a link''s code hash');
select ok(not has_table_privilege('authenticated', 'public.location_requests', 'insert')
          and not has_table_privilege('authenticated', 'public.location_requests', 'update')
          and not has_table_privilege('authenticated', 'public.location_changes', 'insert')
          and not has_table_privilege('authenticated', 'public.location_changes', 'update')
          and not has_table_privilege('authenticated', 'public.location_changes', 'delete'),
  'users have read rights only on links and history');
select is(pg_temp.err_as(:a_owner, 'update public.location_changes set source = ''pin'''), '42501',
  'even the Owner cannot change history directly');

-- ======================================================================== links for an order
create temp table t1 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id, 'channel', 'whatsapp')) as d;
select ok(length((select d ->> 'code' from t1)) = 43 and (select d ->> 'code' from t1) ~ '^[A-Za-z0-9_-]+$',
  'a link code is 43 random URL-safe characters');
select is((select count(*)::int from public.location_requests r, t1 where r.token_hash = extensions.digest(t1.d ->> 'code', 'sha256')),
  1, 'only the hash of the code is stored');
select ok(not exists (select 1 from public.location_requests r, t1 where encode(r.token_hash, 'escape') like '%' || (t1.d ->> 'code') || '%'),
  'the code itself is not stored');
select ok((select (d ->> 'expires_at')::timestamptz between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute' from t1),
  'a link works for 24 hours by default');
select is((select d ->> 'mobile' from t1), (select c.mobile from public.customers c where c.id = (pg_temp.job('LS-000001')).customer_id),
  'the order''s link comes with the customer''s number for WhatsApp');
select ok((select d ->> 'trade_name' from t1) is not null, 'and the branch trade name for the message');
select is((select count(*)::int from public.location_requests r where r.job_id = (pg_temp.job('LS-000001')).id and r.revoked_at is null),
  1, 'one live link per order (the fixture link was stopped)');
select is(pg_temp.door(:b_owner, 'new_link', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id)), 'not_found',
  'another company cannot make a link for this order');
select is(pg_temp.door(:a_owner, 'new_link', jsonb_build_object('job_id', (pg_temp.job('TD-000001')).id)), 'not_found',
  'nor this company for the other''s');
select is(pg_temp.door(:a_reception, 'new_link', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id, 'channel', 'sms')),
  'value_invalid', 'unknown ways of sending are refused (no SMS yet)');

-- ======================================================================== the customer's page
select is(pg_temp.page((select d ->> 'code' from t1)), 'ready', 'the page opens for a live link');
select is(public.locate_page((select d ->> 'code' from t1), :ip::inet) ->> 'branch', (select d ->> 'trade_name' from t1),
  'and shows only the branch trade name');
select is((select array_agg(k order by k) from jsonb_object_keys(public.locate_page((select d ->> 'code' from t1), :ip::inet)) k),
  array['branch', 'state'], 'the page learns nothing else (no name, number, address or order)');
-- The guess swaps the first character; a real code that already starts with 'x' gets 'y' instead (1 run in 64 flaked).
select is(pg_temp.page(case when left((select d ->> 'code' from t1), 1) = 'x' then 'y' else 'x' end
                       || substr((select d ->> 'code' from t1), 2)), 'not_found', 'a guessed code finds nothing');
select is(pg_temp.page('short'), 'not_found', 'a malformed code finds nothing');
select is(pg_temp.capture((select d ->> 'code' from t1), '{"latitude": 0, "longitude": 0}'), 'invalid',
  'a 0,0 point is refused');
select is(pg_temp.capture((select d ->> 'code' from t1), '{"latitude": 95, "longitude": 76}'), 'invalid',
  'an out-of-range point is refused');
select is(pg_temp.capture((select d ->> 'code' from t1), '{"latitude": "9.9", "longitude": 76}'), 'invalid',
  'a point that is not a number is refused');
select is(pg_temp.capture((select d ->> 'code' from t1), '{"latitude": 9.9612345, "longitude": 76.2911119, "accuracy": 18.4}'),
  'saved', 'the customer''s phone saves the point');
select is((select latitude::text || ',' || longitude::text || ',' || location_source from pg_temp.addr('LS-000001')),
  '9.961235,76.291112,customer_link', 'the order''s address now has that point, marked as from the customer');
select is((select changed_by from public.location_changes c, t1 where c.request_id = (t1.d ->> 'request_id')::uuid),
  null, 'the history row names no staff member (the customer gave it)');
select is((select source || '|' || accuracy_m from public.location_changes c, t1
           where c.request_id = (t1.d ->> 'request_id')::uuid),
  'customer_link|18', 'and keeps how it came and how accurate it was');
select is(pg_temp.capture((select d ->> 'code' from t1), '{"latitude": 10.1, "longitude": 76.1}'), 'used',
  'the same link cannot save again (replay)');
select is(pg_temp.page((select d ->> 'code' from t1)), 'used', 'and the page says it was used');
select is((select latitude::text from pg_temp.addr('LS-000001')), '9.961235', 'the replay changed nothing');

-- Expiry, stopping, the company switch.
create temp table t2 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id, 'channel', 'copy')) as d;
select is(pg_temp.page((select d ->> 'code' from t1)), 'expired', 'a newer link stops the older one');
update public.location_requests set expires_at = now() - interval '1 second'
where token_hash = extensions.digest((select d ->> 'code' from t2), 'sha256');
select is(pg_temp.page((select d ->> 'code' from t2)), 'expired', 'an expired link shows "ended"');
select is(pg_temp.capture((select d ->> 'code' from t2), '{"latitude": 10.1, "longitude": 76.1}'), 'expired',
  'and cannot save');
create temp table t3 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id)) as d;
select is(pg_temp.door(:a_verifier, 'revoke', jsonb_build_object('request_id', (select d ->> 'request_id' from t3))),
  'not_allowed', 'someone who cannot change the order cannot stop its link');
select is(pg_temp.door(:a_reception, 'revoke', jsonb_build_object('request_id', (select d ->> 'request_id' from t3))), 'ok',
  'the maker stops a link');
select is(pg_temp.page((select d ->> 'code' from t3)), 'expired', 'a stopped link shows "ended"');
create temp table t4 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id)) as d;
update public.tenant_settings set is_location_link_on = false where tenant_id = :tenant_a;
select is(pg_temp.page((select d ->> 'code' from t4)), 'off', 'switched off: live links stop working');
select is(pg_temp.capture((select d ->> 'code' from t4), '{"latitude": 10.1, "longitude": 76.1}'), 'off', 'and save nothing');
select is(pg_temp.door(:a_reception, 'new_link', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id)), 'locate_off',
  'and no new link can be made');
update public.tenant_settings set is_location_link_on = true where tenant_id = :tenant_a;

-- A Google Maps link from the customer when the phone's location is not allowed.
select is(pg_temp.capture((select d ->> 'code' from t4), '{"link": "https://example.com/maps?q=10.1,76.1"}'), 'invalid',
  'only Google Maps links are taken');
select is(pg_temp.capture((select d ->> 'code' from t4), '{"link": "https://maps.app.goo.gl/abcdef"}'), 'no_point',
  'a link without a point is refused (the server expands short links first)');
select is(pg_temp.capture((select d ->> 'code' from t4), '{"link": "https://www.google.com/maps?q=9.970001,76.280002"}'), 'saved',
  'a Google Maps link with a point saves it');
select is((select latitude::text from pg_temp.addr('LS-000001')), '9.970001', 'on the order''s address');

-- Uses: the Owner allows two saves per link.
select is(pg_temp.door(:a_reception, 'save_settings', '{"on": true, "hours": 24, "uses": 2}'), 'not_allowed',
  'only the Owner changes the settings');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": true, "hours": 0, "uses": 2}'), 'value_invalid',
  'hours must be 1 to 168');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": true, "hours": 48, "uses": 6}'), 'value_invalid',
  'uses must be 1 to 5');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": "yes", "hours": 48, "uses": 2}'), 'value_invalid',
  'the switch must be on or off');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": true, "hours": 48, "uses": 2}'), 'ok', 'the Owner saves them');
create temp table t5 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id)) as d;
select ok((select (d ->> 'expires_at')::timestamptz > now() + interval '47 hours' from t5), 'new links follow the new hours');
select is(pg_temp.capture((select d ->> 'code' from t5), '{"latitude": 9.95, "longitude": 76.25}'), 'saved', 'first save');
select is(pg_temp.capture((select d ->> 'code' from t5), '{"latitude": 9.96, "longitude": 76.26}'), 'saved', 'second save');
select is(pg_temp.capture((select d ->> 'code' from t5), '{"latitude": 9.97, "longitude": 76.27}'), 'used', 'no third');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": true, "hours": 24, "uses": 1}'), 'ok', 'settings back');

-- ======================================================================== first-entry links
create temp table t6 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('branch_id', :a_branch_parent, 'channel', 'whatsapp')) as d;
select ok((select d ->> 'code' from t6) is not null and (select d ->> 'mobile' from t6) is null,
  'a link can be made while a first entry is typed (no order yet)');
select is(pg_temp.door(:a_verifier, 'new_link', jsonb_build_object('branch_id', :a_branch_parent)), 'not_allowed',
  'only people who make first entries can');
select is(pg_temp.door(:b_owner, 'new_link', jsonb_build_object('branch_id', :a_branch_parent)), 'not_found',
  'another company''s branch is not found');
select is(pg_temp.capture((select d ->> 'code' from t6), '{"latitude": 9.991, "longitude": 76.301, "accuracy": 7}'), 'saved',
  'the customer shares before the entry is saved');
select is(pg_temp.value_as(:a_reception, format(
  'select captured_latitude::text from public.location_requests where id = %L', (select d ->> 'request_id' from t6))),
  '9.991000', 'the entry screen sees the point at once (the maker reads its own link)');
select is(pg_temp.value_as(:a_cashier, format(
  'select count(*)::text from public.location_requests where id = %L', (select d ->> 'request_id' from t6))),
  '0', 'others do not see an unattached link');
select is(pg_temp.value_as(:b_owner, format(
  'select count(*)::text from public.location_requests where id = %L', (select d ->> 'request_id' from t6))),
  '0', 'nor does another company');
select is(pg_temp.door(:a_manager, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((pg_temp.job('PD-000001')).id))), 'not_found', 'only the maker attaches it');
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((pg_temp.job('TD-000001')).id))), 'not_found', 'never to another company''s order');
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', '[]'::jsonb)), 'value_invalid', 'it needs an order');
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', 'x')), 'value_invalid', 'a list of orders');
create temp table e6m as select pg_temp.pd_entry(:a_manager, :a_branch_parent) as id;
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((select id from e6m)))), 'not_allowed',
  'never to an order someone else''s entry made (a staff phone cannot pass as the customer''s)');
create temp table e6o as select pg_temp.pd_entry(:a_reception, :a_branch_parent) as id;
-- (Everything here runs in one transaction, so the order is dated back by hand, past the row rules.)
set local session_replication_role = replica;
update public.jobs set created_at = now() - interval '1 day' where id = (select id from e6o);
set local session_replication_role = origin;
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((select id from e6o)))), 'not_allowed',
  'nor to the maker''s own order saved before the link was made');
create temp table e6 as select pg_temp.pd_entry(:a_reception, :a_branch_parent) as id;
select ok((select id from e6) is not null, 'the entry is saved');
select is((pg_temp.door_data(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((select id from e6)))) ->> 'applied'), 'true',
  'once saved, the entry''s orders get the link and the point given');
select is((select latitude::text || ',' || location_source from pg_temp.addr('PD-000001')), '9.991000,customer_link',
  'the order''s address has the customer''s point');
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t6),
  'job_ids', jsonb_build_array((select id from e6)))), 'locate_attached', 'a link is attached once');
-- A link attached before the customer answers puts the point on the address when they do.
create temp table t7 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('branch_id', :a_branch_parent, 'channel', 'email')) as d;
create temp table e7 as select pg_temp.pd_entry(:a_reception, :a_branch_parent) as id;
select is(pg_temp.door(:a_reception, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t7),
  'job_ids', jsonb_build_array((select id from e7)))), 'ok', 'attached before the customer answers');
select is(pg_temp.capture((select d ->> 'code' from t7), '{"latitude": 9.992, "longitude": 76.302}'), 'saved', 'they answer later');
select is((select latitude::text from pg_temp.addr('PD-000001')), '9.992000', 'and the address follows');
-- Too many first-entry links in an hour.
select is((select count(*)::int from generate_series(1, 30) g
           where pg_temp.door(:a_manager, 'new_link', jsonb_build_object('branch_id', :a_branch_parent)) = 'ok'), 30,
  '30 first-entry links an hour per person');
select is(pg_temp.door(:a_manager, 'new_link', jsonb_build_object('branch_id', :a_branch_parent)), 'locate_too_many',
  'then the next waits');
-- The first entry accepts "Location link sent".
select is(public.jobs_action(pg_temp.session(:a_reception), :ip::inet, 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
                     'mobile', '9833300001', 'customer_name', 'Link Customer', 'order_source', 'phone',
                     'needs_text', 'Location link test', 'duplicate_reason', 'test', 'location_kind', 'location_link',
                     'new_address', jsonb_build_object('address_text', '5 Link Road', 'pin_code', '682020'))))
  -> 'data' -> 'jobs' -> 0 ->> 'id' is not null, true, 'a first entry can say "Location link sent"');
select is((select location_kind from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '9833300001'),
  'location_link', 'and keeps it');

-- ======================================================================== staff change the point any time
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.981, 'longitude', 76.281)), 'ok', 'staff drop or drag a pin');
select is((select latitude::text || ',' || location_source from pg_temp.addr('LS-000001')), '9.981000,pin', 'the point moves');
select is((select changed_by::text || ',' || previous_latitude::text from public.location_changes c
           where c.job_id = (pg_temp.job('LS-000001')).id and c.source = 'pin' order by c.created_at desc limit 1),
  :a_reception || ',9.992000', 'history keeps who moved it and where it was (the address is shared with PD-000001)');
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'map_link', 'link', 'https://maps.google.com/?q=9.982,76.282')), 'ok', 'or paste a Google Maps link');
select is((select latitude::text || ',' || location_source from pg_temp.addr('LS-000001')), '9.982000,map_link',
  'the point comes from the link (and says so)');
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'map_link', 'link', 'https://maps.app.goo.gl/abc')), 'locate_link_no_point', 'a link with no point is refused');
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 'x', 'longitude', 76.2)), 'value_invalid', 'a pin must be numbers');
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'teleport', 'latitude', 9.9, 'longitude', 76.2)), 'value_invalid', 'unknown ways are refused');
select is(pg_temp.door(:b_owner, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.9, 'longitude', 76.2)), 'not_found', 'another company cannot move it');
select is(pg_temp.door(:a_field1, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.9, 'longitude', 76.2)), 'not_found', 'nor staff who cannot see the order');
select is(pg_temp.door(:a_verifier, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.9, 'longitude', 76.2)), 'not_allowed', 'nor staff who see it but may not change it');
select is(pg_temp.door(:a_field2, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.983, 'longitude', 76.283)), 'ok', 'the field person on the order can correct it on site');
select is(pg_temp.door(:a_reception, 'set_point', '{"source": "pin", "latitude": 9.9, "longitude": 76.2, "job_id": "nope"}'),
  'value_invalid', 'a malformed order id is a refusal, not an error');
select is((select latitude::text from pg_temp.addr('LS-000001')), '9.983000', 'refusals changed nothing');

-- The address keeps the given point.
update public.customer_addresses set landmark = 'Near the new temple'
where id = (pg_temp.addr('LS-000001')).id;
select is((select latitude::text || ',' || location_source from pg_temp.addr('LS-000001')), '9.983000,pin',
  'another save of the address keeps the point');
select is(pg_temp.err_as(:a_owner, format(
  'update public.customer_addresses set latitude = 1, longitude = 1, location_source = ''pin'' where id = %L',
  (pg_temp.addr('LS-000001')).id)), 'ok', 'a direct save by a user is accepted ...');
select is((select latitude::text from pg_temp.addr('LS-000001')), '9.983000', '... but cannot set the point itself');

-- ======================================================================== history
select is((select count(*)::int from public.location_changes c where c.job_id = (pg_temp.job('LS-000001')).id) >= 5, true,
  'every change is kept');
select throws_ok(format('delete from public.location_changes where job_id = %L', (pg_temp.job('LS-000001')).id), '42501',
  null, 'history is never deleted, not even by trusted code');
select throws_ok(format('update public.location_changes set latitude = 1 where job_id = %L', (pg_temp.job('LS-000001')).id),
  '42501', null, 'history points are never edited');
select is(pg_temp.value_as(:a_reception, format(
  'select count(*)::text from public.location_changes where job_id = %L', (pg_temp.job('LS-000001')).id)) <> '0', true,
  'staff who see the order see its history');
select is(pg_temp.value_as(:b_owner, format(
  'select count(*)::text from public.location_changes where job_id = %L', (pg_temp.job('LS-000001')).id)), '0',
  'another company sees none of it');
select is(pg_temp.value_as(:a_field1, format(
  'select count(*)::text from public.location_changes where job_id = %L', (pg_temp.job('LS-000001')).id)), '0',
  'field staff not on the order see none of it');
select is((select count(*)::int from public.activity_log l, jsonb_each(coalesce(l.new_values, '{}') || coalesce(l.old_values, '{}')) e
           where l.action like 'locate.%'
             and e.key in ('latitude', 'longitude', 'previous_latitude', 'previous_longitude', 'accuracy_m', 'captured_latitude',
                           'captured_longitude', 'captured_accuracy_m', 'token_hash')
             and e.value is distinct from '"[hidden]"'::jsonb and e.value <> 'null'::jsonb), 0,
  'the activity log never holds a point or a code hash');
select ok(exists (select 1 from public.activity_log l where l.action = 'locate.change.created'
                  and l.ip_address = :ip::inet), 'staff changes are logged with the verified address');

-- ======================================================================== the order's location panel (signed-in read)
select is(pg_temp.value_as(:a_reception, format('select (public.locate_job(%L) ->> ''can_change'')',
  (pg_temp.job('LS-000001')).id)), 'true', 'staff who may change the order are told so');
select is(pg_temp.value_as(:a_verifier, format('select (public.locate_job(%L) ->> ''can_change'')',
  (pg_temp.job('LS-000001')).id)), 'false', 'staff who only see it are not');
select is(pg_temp.value_as(:a_reception, format('select (public.locate_job(%L) ->> ''latitude'')',
  (pg_temp.job('LS-000001')).id)), '9.983000', 'the panel shows the address''s point');
select ok(pg_temp.value_as(:a_reception, format('select jsonb_array_length(public.locate_job(%L) -> ''history'')::text',
  (pg_temp.job('LS-000001')).id))::int >= 5, 'with its history');
select is(pg_temp.value_as(:a_reception, format(
  'select (public.locate_job(%L)::text ~ ''"(code|token|token_hash)"'')::text', (pg_temp.job('LS-000001')).id)), 'false',
  'never a link code');
select is(pg_temp.value_as(:b_owner, format('select public.locate_job(%L)::text', (pg_temp.job('LS-000001')).id)), null,
  'another company gets nothing');
select is(pg_temp.value_as(:a_field1, format('select public.locate_job(%L)::text', (pg_temp.job('LS-000001')).id)), null,
  'nor staff who cannot see the order');
select ok(not has_function_privilege('anon', 'public.locate_job(uuid)', 'execute'), 'the public cannot read it');

-- An entry that also made a service at the branch: that order has no address and is skipped.
create temp table t10 as select pg_temp.door_data(:a_owner, 'new_link', jsonb_build_object('branch_id', :a_branch_parent)) as d;
select is(pg_temp.door(:a_owner, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t10),
  'job_ids', jsonb_build_array((pg_temp.job('LS-970001')).id))), 'locate_no_address', 'orders without an address take no link');
create temp table e10 as select pg_temp.pd_entry(:a_owner, :a_branch_parent) as id;
select is(pg_temp.door(:a_owner, 'attach', jsonb_build_object('request_id', (select d ->> 'request_id' from t10),
  'job_ids', jsonb_build_array((pg_temp.job('LS-970001')).id, (select id from e10)))), 'ok',
  'with others that have one, it is skipped');
select is((select job_id from public.location_requests where id = (select d ->> 'request_id' from t10)::uuid),
  (select id from e10), 'the link belongs to the order with the address');

-- ======================================================================== every other way the point moves (review B1)
create function pg_temp.jdoor(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.jobs_action(pg_temp.session(p_user), '198.51.100.81'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;
-- The history line that set this point (all lines here share one transaction time).
create function pg_temp.change_to(p_address uuid, p_lat numeric) returns public.location_changes
language sql as $$
  select * from public.location_changes c where c.address_id = p_address and c.latitude = p_lat limit 1
$$;

-- 1. The address's Google Maps link edited on the customer screen.
create temp table b1 as select (pg_temp.addr('LS-000001')).id as address_id, (pg_temp.addr('LS-000001')).latitude as before_lat,
  (select count(*) from public.location_changes c where c.address_id = (pg_temp.addr('LS-000001')).id) as n;
select is(pg_temp.err_as(:a_owner, format(
  'update public.customer_addresses set map_link = %L where id = %L',
  'https://www.google.com/maps?q=10.555555,76.444444', (select address_id from b1))), 'ok',
  'the Owner edits the address''s Google Maps link on the customer screen');
select is((select latitude::text || ',' || location_source from pg_temp.addr('LS-000001')), '10.555555,map_link',
  'the point follows the new link');
select is((select count(*) from public.location_changes c where c.address_id = (select address_id from b1)) - (select n from b1), 1::bigint,
  'and a history line is added');
select is((select source || ',' || latitude::text || ',' || previous_latitude::text || ',' || changed_by::text
           from pg_temp.change_to((select address_id from b1), 10.555555)),
  'map_link,10.555555,' || (select before_lat::text from b1) || ',' || :a_owner,
  'with how, the new point, the point before and who');
select is(pg_temp.err_as(:a_owner, format(
  'with f as (select set_config(''app.locate_point'', ''on'', true)) update public.customer_addresses set map_link = %L where id = %L and exists (select 1 from f)',
  'https://www.google.com/maps?q=10.666666,76.444444', (select address_id from b1))), 'ok',
  'a user who sets the location door''s own switch ...');
select is((select latitude::text from pg_temp.change_to((select address_id from b1), 10.666666)), '10.666666',
  '... still leaves a history line');

-- 2. A later first entry gives an address with no map link its first one.
create temp table b2 as select (public.jobs_action(pg_temp.session(:a_reception), :ip::inet, 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
                     'mobile', '9833300002', 'customer_name', 'Repeat Customer', 'order_source', 'phone',
                     'needs_text', 'First visit', 'duplicate_reason', 'test',
                     'new_address', jsonb_build_object('address_text', '7 Repeat Road', 'pin_code', '682020'))))
  -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid as job_id;
create temp table b2a as select j.address_id from public.jobs j where j.id = (select job_id from b2);
select is(pg_temp.door(:a_reception, 'new_link', jsonb_build_object('job_id', (select job_id from b2))), 'ok',
  'a repeat customer: a link for the first order ...');
select is(pg_temp.capture((select (pg_temp.door_data(:a_reception, 'new_link', jsonb_build_object('job_id', (select job_id from b2)))) ->> 'code'),
  '{"latitude": 9.931, "longitude": 76.261}'), 'saved', '... and the customer''s phone gives the point');
select is(pg_temp.jdoor(:a_reception, 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
                     'mobile', '9833300002', 'order_source', 'phone', 'needs_text', 'Second visit', 'duplicate_reason', 'test',
                     'address_id', (select address_id from b2a), 'location_kind', 'map_link',
                     'location_link', 'https://maps.google.com/?q=9.941000,76.271000'))), 'ok',
  'the next first entry comes with a Google Maps link');
select is((select source || ',' || latitude::text || ',' || previous_latitude::text || ',' || changed_by::text
           from pg_temp.change_to((select address_id from b2a), 9.941)),
  'map_link,9.941000,9.931000,' || :a_reception,
  'the customer''s point it replaced is kept in the history');

-- 3. A pending lead's location given on its card.
create temp table b3 as select (public.jobs_action(pg_temp.session(:a_reception), :ip::inet, 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
                     'mobile', '9833300003', 'customer_name', 'Lead Customer', 'order_source', 'phone',
                     'needs_text', 'Lead', 'duplicate_reason', 'test', 'location_kind', 'whatsapp',
                     'new_address', jsonb_build_object('address_text', '9 Lead Road', 'pin_code', '682020'))))
  -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid as job_id;
create temp table b3a as select j.address_id, (select count(*) from public.location_changes c where c.address_id = j.address_id) as n
  from public.jobs j where j.id = (select job_id from b3);
select is(pg_temp.jdoor(:a_reception, 'set_lead_location', jsonb_build_object('job_id', (select job_id from b3),
  'kind', 'map_link', 'link', 'https://maps.google.com/?q=9.951000,76.291000')), 'ok', 'the pending lead''s location is given');
select is((select count(*) from public.location_changes c where c.address_id = (select address_id from b3a)) - (select n from b3a),
  1::bigint, 'and the point it set is in the history');
select is((select source || ',' || latitude::text || ',' || changed_by::text from pg_temp.change_to((select address_id from b3a), 9.951)),
  'map_link,9.951000,' || :a_reception, 'with how and who');

-- ======================================================================== stale links (review S1)
create temp table s1 as select pg_temp.door_data(:a_reception, 'new_link', jsonb_build_object('job_id', (select job_id from b2))) as d;
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (select job_id from b2),
  'source', 'pin', 'latitude', 9.961, 'longitude', 76.281)), 'ok', 'staff place the pin after sending a link');
select is(pg_temp.page((select d ->> 'code' from s1)), 'expired', 'the link sent earlier stops');
select is(pg_temp.capture((select d ->> 'code' from s1), '{"latitude": 12.9, "longitude": 77.5}'), 'expired',
  'so the customer opening it later cannot move the staff pin');
select is((select latitude::text || ',' || location_source from public.customer_addresses where id = (select address_id from b2a)),
  '9.961000,pin', 'the pin stays');
create temp table s1b as select pg_temp.door_data(:a_reception, 'new_link', jsonb_build_object('job_id', (select job_id from b3))) as d;
update public.jobs set cancelled_at = now(), cancelled_by = :a_reception, cancel_reason = 'customer_cancelled'
where id = (select job_id from b3);
select is(pg_temp.page((select d ->> 'code' from s1b)), 'expired', 'a cancelled order''s link ends');
select is(pg_temp.capture((select d ->> 'code' from s1b), '{"latitude": 12.9, "longitude": 77.5}'), 'expired',
  'and writes nothing');

-- ======================================================================== a link that never reached its order (review S3)
select is(pg_temp.value_as(:a_reception, format('select public.locate_job(%L) ->> ''link_missing''',
  (select j.id from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '9833300001'))), 'true',
  'an order saved as "Location link" with no link tied to it says so');
select is(pg_temp.value_as(:a_reception, format('select public.locate_job(%L) ->> ''link_missing''', (select id from e6))), 'false',
  'an order with its link does not');

-- ======================================================================== switching off stops links for good (N5)
create temp table n5 as select pg_temp.door_data(:a_reception, 'new_link', jsonb_build_object('job_id', (select job_id from b2))) as d;
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": false, "hours": 24, "uses": 1}'), 'ok', 'the Owner switches links off');
select is(pg_temp.door(:a_owner, 'save_settings', '{"on": true, "hours": 24, "uses": 1}'), 'ok', 'and on again');
select is(pg_temp.page((select d ->> 'code' from n5)), 'expired', 'a link sent before stays stopped');

-- ======================================================================== anonymise and clean-up
update public.customer_addresses set erased_at = now() where id = (pg_temp.addr('LS-000001')).id;
select is((select count(*)::int from public.location_changes c
           where c.address_id = (select address_id from pg_temp.job('LS-000001')) and c.latitude is not null), 0,
  'anonymise erases every history point of the address');
select is((select count(*)::int from public.location_requests r
           where r.address_id = (select address_id from pg_temp.job('LS-000001')) and (r.captured_latitude is not null or r.revoked_at is null)), 0,
  'and its links'' points, and stops its links');
select is(pg_temp.door(:a_reception, 'set_point', jsonb_build_object('job_id', (pg_temp.job('LS-000001')).id,
  'source', 'pin', 'latitude', 9.9, 'longitude', 76.2)), 'locate_no_address', 'an erased address takes no new point');
create temp table t8 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('branch_id', :a_branch_parent)) as d;
select is(pg_temp.capture((select d ->> 'code' from t8), '{"latitude": 9.9, "longitude": 76.2}'), 'saved', 'an unattached capture');
select is(app.run_locate_retention(now() + interval '2 days') >= 0, true, 'the clean-up runs');
select is((select captured_latitude::text from public.location_requests where id = ((select d ->> 'request_id' from t8))::uuid),
  '9.900000', 'it keeps a point while its link may still be attached');
select is(app.run_locate_retention(now() + interval '9 days') >= 1, true, 'later ...');
select is((select captured_latitude from public.location_requests where id = ((select d ->> 'request_id' from t8))::uuid), null,
  '... a point that never reached an order is erased');

-- ======================================================================== wrong-code limit
select is((select count(*)::int from generate_series(1, 20) g
           where pg_temp.page(repeat('z', 42) || g, '203.0.113.9') = 'not_found'), 20, 'twenty wrong codes from one address');
create temp table t9 as select pg_temp.door_data(:a_reception, 'new_link',
  jsonb_build_object('branch_id', :a_branch_parent)) as d;
select is((select count(*)::int from locate_private.misses where ip_address = '203.0.113.9'::inet), 20,
  'each wrong code is counted against the visitor address');
select is(pg_temp.page((select d ->> 'code' from t9), '203.0.113.9'), 'ready',
  'but a real code still works from that address (many phones share one mobile network address)');
select is(pg_temp.capture((select d ->> 'code' from t9), '{"latitude": 9.9, "longitude": 76.2}', '203.0.113.9'), 'saved',
  'and saves');

select * from finish();
rollback;
