-- What a Quick Entry left out can be filled in later (Phase 1 section 7.3, DL-5419).
begin;
\ir _fixtures.psql

select no_plan();
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid(); v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.jobs_action(v_session, '198.51.100.80'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || case when v_hint ~ '^[a-z0-9_]+(,[a-z0-9_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v -> 'data' #>> '{}', 'ok');
end;
$$;

-- A delivery entered with neither number nor address, as a Quick Entry leaves it.
create function pg_temp.bare(p_name text) returns uuid
language plpgsql as $$
declare v_customer uuid; v_job uuid;
begin
  insert into public.customers (tenant_id, name, source) values ('d1000000-0000-4000-8000-000000000000', p_name, 'phone')
  returning id into v_customer;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, is_number_pending, order_source, needs_text,
                           requested_on, stage_id, created_by, first_entry_by)
  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001',
         'PD-' || (980000 + (select count(*) from public.customers c where c.name like 'Quick %')), v_customer, true, 'phone', 'Quick entry', app.tenant_today('d1000000-0000-4000-8000-000000000000'),
         (select s.id from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'new' order by s.sort_order limit 1),
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
  returning id into v_job;
  return v_job;
end;
$$;

create temp table t (k text primary key, id uuid);
insert into t values ('one', pg_temp.bare('Quick One')), ('two', pg_temp.bare('Quick Two'));

-- A new address, typed on the order page.
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'one'), 'patch',
  jsonb_build_object('new_address', jsonb_build_object('address_text', '5 Harbour Road', 'pin_code', '682001', 'landmark', 'Clock tower'),
                     'needs_text', 'Two boxes', 'requested_window', '4 to 6 PM'))), 'ok', 'the desk adds what was left out');
select is((select a.address_text || ' / ' || a.landmark || ' / ' || j.needs_text || ' / ' || j.requested_window
           from public.jobs j join public.customer_addresses a on a.id = j.address_id and a.customer_id = j.customer_id
           where j.id = (select id from t where k = 'one')), '5 Harbour Road / Clock tower / Two boxes / 4 to 6 PM',
  'the order has its address, needs and time');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'one'), 'patch',
  jsonb_build_object('new_address', jsonb_build_object('address_text', '')))), 'error address_required', 'an empty address is refused');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'one'), 'patch',
  jsonb_build_object('address_id', (select a.id from public.customer_addresses a where a.tenant_id = :tenant_a
    and a.customer_id <> (select j.customer_id from public.jobs j where j.id = (select id from t where k = 'one')) limit 1)))), 'error address_invalid',
  'another customer''s address is refused');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'one'), 'patch',
  '{"needs_text": "Only the words"}'::jsonb)), 'ok', 'the words alone');
select ok((select address_id is not null and needs_text = 'Only the words' from public.jobs where id = (select id from t where k = 'one')),
  'leave the address as it was');

-- The mobile added later belongs to a customer who is already there: the typed address goes along.
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'one'), 'mobile', '9811100002')), 
  'd1d00000-0000-4000-8000-000000000002', 'the order moves to the customer with that number');
select is((select a.address_text || ' / ' || a.landmark || ' / ' || a.is_default from public.jobs j
           join public.customer_addresses a on a.id = j.address_id and a.customer_id = j.customer_id
           where j.id = (select id from t where k = 'one')), '5 Harbour Road / Clock tower / false',
  'and keeps the address that was typed on it, now saved with that customer');

-- The same address typed again is not saved twice.
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'two'), 'patch',
  jsonb_build_object('new_address', jsonb_build_object('address_text', '5 Harbour Road', 'pin_code', '682001', 'landmark', 'Clock tower')))), 'ok',
  'a second quick order to the same place');
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'two'), 'mobile', '9811100002')),
  'd1d00000-0000-4000-8000-000000000002', 'for the same customer');
select is((select count(*) from public.customer_addresses where customer_id = 'd1d00000-0000-4000-8000-000000000002'
           and address_text = '5 Harbour Road'), 1::bigint, 'uses the address already saved');

-- An order without an address stays without one.
insert into t values ('three', pg_temp.bare('Quick Three'));
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'three'), 'mobile', '9811100002')),
  'd1d00000-0000-4000-8000-000000000002', 'a quick order with no address');
select is((select address_id from public.jobs where id = (select id from t where k = 'three')), null, 'has none afterwards either');
select ok(not has_function_privilege('authenticated', 'app.jobs_address_moved(uuid, uuid, uuid)', 'execute'),
  'moving an address is not open to anyone');

-- The address changes: the map link of the old one and the location link sent for it stop.
insert into t values ('four', pg_temp.bare('Quick Four'));
create function pg_temp.new_address(p_k text, p_text text, p_extra jsonb default '{}') returns text language sql as $$
  select pg_temp.door('d1c00000-0000-4000-8000-000000000003', 'update_job_request', jsonb_build_object('job_id', (select id from t where k = p_k),
    'patch', jsonb_build_object('new_address', jsonb_build_object('address_text', p_text, 'pin_code', '682001') || p_extra))) $$;
create function pg_temp.sent(p_k text) returns void language sql as $$
  insert into public.location_requests (tenant_id, branch_id, job_id, address_id, customer_id, token_hash, channel, expires_at, attached_at)
  select j.tenant_id, j.branch_id, j.id, j.address_id, j.customer_id, extensions.digest(p_k || repeat('x', 40), 'sha256'), 'copy', now() + interval '1 day', now()
  from public.jobs j where j.id = (select id from t where k = p_k) $$;
create function pg_temp.location(p_k text) returns text language sql as $$
  select j.location_kind || ' ' || coalesce(j.location_link, '-') from public.jobs j where j.id = (select id from t where k = p_k) $$;
select is(pg_temp.new_address('four', '1 Old Lane', '{"map_link": "https://www.google.com/maps?q=9.950000,76.250000"}'), 'ok', 'an address with a map link');
select is(pg_temp.location('four'), 'map_link https://www.google.com/maps?q=9.950000,76.250000', 'gives the order that link');
select pg_temp.sent('four');
select is(pg_temp.new_address('four', '2 New Lane'), 'ok', 'then the customer moves to another address');
select is(pg_temp.location('four'), 'typed -', 'and the driver is no longer sent to the old link');
select ok((select revoked_at is not null from public.location_requests where job_id = (select id from t where k = 'four')),
  'the location link sent for the old address stops');
select throws_ok($$ update public.jobs set location_link = 'https://www.google.com/maps?q=9.9,76.2', location_kind = 'map_link'
  where id = (select id from t where k = 'four') $$, '23514', null, 'the link alone stays fixed after the first entry');

-- The number is added while a location link is open: the link follows the order's address.
insert into t values ('five', pg_temp.bare('Quick Five'));
select is(pg_temp.new_address('five', '3 Open Link Lane'), 'ok', 'an order waiting for its location');
select pg_temp.sent('five');
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'five'), 'mobile', '9811100002')),
  'd1d00000-0000-4000-8000-000000000002', 'gets its number');
select ok((select r.address_id = j.address_id and r.customer_id = j.customer_id and r.revoked_at is null
           from public.location_requests r join public.jobs j on j.id = r.job_id where j.id = (select id from t where k = 'five')),
  'and the open link fills in the address the order now has');

-- A point the desk took from a pasted link goes along, once for the whole trip.
insert into t values ('six', pg_temp.bare('Quick Six')), ('seven', pg_temp.bare('Quick Seven'));
do $$ declare v_trip uuid; begin
  insert into public.trips (tenant_id, branch_id) select tenant_id, branch_id from public.jobs where id = (select id from t where k = 'six')
  returning id into v_trip;
  update public.jobs set trip_id = v_trip, customer_id = (select customer_id from public.jobs where id = (select id from t where k = 'six'))
  where id in (select id from t where k in ('six', 'seven'));
end $$;
select is(pg_temp.new_address('six', '4 Hill Lane'), 'ok', 'a trip of two orders');
update public.jobs set address_id = (select address_id from public.jobs where id = (select id from t where k = 'six'))
where id = (select id from t where k = 'seven');
do $$ begin
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.5, longitude = 76.5, location_source = 'map_link'
  where id = (select address_id from public.jobs where id = (select id from t where k = 'six'));
  perform set_config('app.locate_point', '', true);
end $$;
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'six'), 'mobile', '9811100002')),
  'd1d00000-0000-4000-8000-000000000002', 'gets its number');
select is((select string_agg(distinct a.id::text, ',') from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000002'
           and a.address_text = '4 Hill Lane' and a.latitude = 9.5 and a.location_source = 'map_link'),
  (select string_agg(distinct j.address_id::text, ',') from public.jobs j where j.id in (select id from t where k in ('six', 'seven'))),
  'both orders have the one copy, with its point');

-- A saved address with a point is used for the same words without one; a deleted one does not come back.
insert into t values ('eight', pg_temp.bare('Quick Eight')), ('nine', pg_temp.bare('Quick Nine'));
select is(pg_temp.new_address('eight', '4 hill lane'), 'ok', 'the same words, no point');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'mobile', '9811100002'));
select is((select address_id from public.jobs where id = (select id from t where k = 'eight')),
  (select address_id from public.jobs where id = (select id from t where k = 'six')), 'the saved address with its point is used');
select is(pg_temp.new_address('nine', '5 Gone Lane'), 'ok', 'an address');
update public.customer_addresses set deleted_at = now(), deleted_by = 'd1c00000-0000-4000-8000-000000000001', delete_reason = 'Test'
where id = (select address_id from public.jobs where id = (select id from t where k = 'nine'));
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'nine'), 'mobile', '9811100002'));
select is((select address_id from public.jobs where id = (select id from t where k = 'nine')), null, 'that was deleted stays deleted');

-- A booked slot keeps its day and time.
insert into public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at, slot_ends_at, job_id)
select tenant_id, branch_id, workspace_id, now() + interval '1 day', now() + interval '1 day 1 hour', id from public.jobs where id = (select id from t where k = 'eight');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'patch',
  '{"requested_window": "later"}'::jsonb)), 'error slot_booked', 'the time of a booked slot changes with the slot');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'patch',
  '{"needs_text": "Three boxes"}'::jsonb)), 'ok', 'the rest can be changed');

select * from finish();
rollback;
