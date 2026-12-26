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
create function pg_temp.bare(p_name text, p_link text default null) returns uuid
language plpgsql as $$
declare v_customer uuid; v_job uuid;
begin
  insert into public.customers (tenant_id, name, source) values ('d1000000-0000-4000-8000-000000000000', p_name, 'phone')
  returning id into v_customer;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, is_number_pending, order_source, needs_text,
                           requested_on, stage_id, created_by, first_entry_by, location_kind, location_link)
  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001',
         'PD-' || (980000 + (select count(*) from public.customers c where c.name like 'Quick %')), v_customer, true, 'phone', 'Quick entry', app.tenant_today('d1000000-0000-4000-8000-000000000000'),
         (select s.id from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'new' order by s.sort_order limit 1),
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003',
         case when p_link is null then 'none' else 'map_link' end, p_link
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

-- A booked slot keeps its day and time, while time slots are on.
insert into public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at, slot_ends_at, job_id)
select tenant_id, branch_id, workspace_id, now() + interval '1 day', now() + interval '1 day 1 hour', id from public.jobs where id = (select id from t where k = 'eight');
update public.tenant_settings set is_appointments_on = true where tenant_id = :tenant_a;
insert into public.appointment_settings (tenant_id, branch_id, workspace_id, is_slots_on)
values (:tenant_a, 'd1b00000-0000-4000-8000-000000000001', :ws_pd, true)
on conflict (tenant_id, branch_id, workspace_id) do update set is_slots_on = true;
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'patch',
  '{"requested_window": "later"}'::jsonb)), 'error slot_booked', 'the time of a booked slot changes with the slot');
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'patch',
  '{"needs_text": "Three boxes"}'::jsonb)), 'ok', 'the rest can be changed');
update public.appointment_settings set is_slots_on = false where tenant_id = :tenant_a and workspace_id = :ws_pd;
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'eight'), 'patch',
  '{"requested_window": "later"}'::jsonb)), 'ok', 'with time slots switched off, the time is changed here');

-- The first address of an order that came with a map link: the link stays, and the address gets it.
insert into t values ('ten', pg_temp.bare('Quick Ten', 'https://www.google.com/maps?q=9.970000,76.270000')),
  ('eleven', pg_temp.bare('Quick Eleven', 'https://www.google.com/maps?q=9.970000,76.270000')), ('twelve', pg_temp.bare('Quick Twelve', 'https://www.google.com/maps?q=9.970000,76.270000'));
select is(pg_temp.new_address('ten', '7 First Lane'), 'ok', 'the first address of an order with a link');
select is(pg_temp.location('ten'), 'map_link https://www.google.com/maps?q=9.970000,76.270000', 'keeps the link the customer gave');
select is((select a.map_link || ' ' || a.location_source || ' ' || a.latitude from public.customer_addresses a join public.jobs j on j.address_id = a.id
           where j.id = (select id from t where k = 'ten')), 'https://www.google.com/maps?q=9.970000,76.270000 map_link 9.970000',
  'and the address has it too');
select is(pg_temp.new_address('eleven', '8 First Lane', '{"map_link": "https://www.google.com/maps?q=9.980000,76.280000"}'), 'ok', 'an address with its own link');
select is(pg_temp.location('eleven'), 'map_link https://www.google.com/maps?q=9.980000,76.280000', 'is newer than the first one');
-- A point the customer set on the saved address is not moved by the order's link.
do $$ declare v_a uuid; begin
  insert into public.customer_addresses (tenant_id, customer_id, address_text, address_line1, country_code, pin_code)
  select tenant_id, customer_id, '9 Point Lane', '9 Point Lane', 'IN', '682001' from public.jobs where id = (select id from t where k = 'twelve')
  returning id into v_a;
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.6, longitude = 76.6, location_source = 'customer_link' where id = v_a;
  perform set_config('app.locate_point', '', true);
  insert into t values ('twelve address', v_a);
end $$;
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'twelve'), 'patch',
  jsonb_build_object('address_id', (select id from t where k = 'twelve address')))), 'ok', 'a saved address with its own point');
select is((select j.location_kind || ' ' || a.location_source || ' ' || a.latitude from public.customer_addresses a join public.jobs j on j.address_id = a.id
           where j.id = (select id from t where k = 'twelve')), 'map_link customer_link 9.600000', 'keeps that point');

-- Nor is one the desk took from a pasted link: such a point stands on an address without a link of its own.
create function pg_temp.place(p_k text, p_text text, p_link text, p_lat numeric, p_lng numeric) returns void language plpgsql as $$
declare v_a uuid; begin
  insert into public.customer_addresses (tenant_id, customer_id, address_text, address_line1, country_code, pin_code, map_link)
  select tenant_id, customer_id, p_text, p_text, 'IN', '682001', p_link from public.jobs where id = (select id from t where k = p_k)
  returning id into v_a;
  if p_lat is not null then
    perform set_config('app.locate_point', 'on', true);
    update public.customer_addresses set latitude = p_lat, longitude = p_lng, location_source = 'map_link' where id = v_a;
    perform set_config('app.locate_point', '', true);
  end if;
  insert into t values (p_k || ' address', v_a);
end $$;
insert into t values ('desk point', pg_temp.bare('Quick Desk', 'https://www.google.com/maps?q=9.970000,76.270000')),
  ('own link', pg_temp.bare('Quick Own', 'https://www.google.com/maps?q=9.970000,76.270000'));
select pg_temp.place('desk point', '9 Desk Lane', null, 9.99, 76.29);
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'desk point'), 'patch',
  jsonb_build_object('address_id', (select id from t where k = 'desk point address')))), 'ok', 'a saved address the desk placed');
select is((select a.latitude || ' ' || coalesce(a.map_link, '-') from public.customer_addresses a where a.id = (select id from t where k = 'desk point address')),
  '9.990000 -', 'stays where the desk put it');
-- A saved address with an older link: the order keeps the link given for it, as at New entry.
select pg_temp.place('own link', '9 Own Lane', 'https://www.google.com/maps?q=9.910000,76.210000', null, null);
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'own link'), 'patch',
  jsonb_build_object('address_id', (select id from t where k = 'own link address')))), 'ok', 'a saved address with its own link');
select is((select j.location_link || ' ' || a.map_link from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'own link')),
  'https://www.google.com/maps?q=9.970000,76.270000 https://www.google.com/maps?q=9.910000,76.210000', 'both keep what they had');

-- An order at the branch lets go of its address: no link, and the kind says so.
do $$ declare v_customer uuid; v_address uuid; v_job uuid; begin
  insert into public.customers (tenant_id, name, source) values ('d1000000-0000-4000-8000-000000000000', 'Quick Branch', 'phone') returning id into v_customer;
  insert into public.customer_addresses (tenant_id, customer_id, address_text, address_line1, country_code, pin_code, map_link)
  values ('d1000000-0000-4000-8000-000000000000', v_customer, '6 Branch Lane', '6 Branch Lane', 'IN', '682001', 'https://www.google.com/maps?q=9.970000,76.270000')
  returning id into v_address;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_number_pending, is_at_customer_home, order_source,
                           needs_text, requested_on, stage_id, created_by, first_entry_by, location_kind, location_link)
  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', s.workspace_id, 'PD-989999', v_customer, v_address, true, false,
         'phone', 'At the branch', app.tenant_today('d1000000-0000-4000-8000-000000000000'), s.id, 'd1c00000-0000-4000-8000-000000000003',
         'd1c00000-0000-4000-8000-000000000003', 'map_link', 'https://www.google.com/maps?q=9.970000,76.270000'
  from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000003' and s.tag = 'new' order by s.sort_order limit 1
  returning id into v_job;
  insert into t values ('at branch', v_job);
end $$;
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'at branch'), 'patch',
  '{"address_id": null}'::jsonb)), 'ok', 'an order at the branch needs no address');
select is(pg_temp.location('at branch'), 'typed -', 'and has no link left');

-- A new number (nobody has it yet): every order of the trip keeps its address, a deleted one too.
insert into t values ('thirteen', pg_temp.bare('Quick Thirteen')), ('fourteen', pg_temp.bare('Quick Fourteen'));
do $$ declare v_trip uuid; begin
  insert into public.trips (tenant_id, branch_id) select tenant_id, branch_id from public.jobs where id = (select id from t where k = 'thirteen')
  returning id into v_trip;
  update public.jobs set trip_id = v_trip, customer_id = (select customer_id from public.jobs where id = (select id from t where k = 'thirteen'))
  where id in (select id from t where k in ('thirteen', 'fourteen'));
end $$;
select is(pg_temp.new_address('thirteen', '8 Trip Lane'), 'ok', 'a trip with one address');
update public.jobs set address_id = (select address_id from public.jobs where id = (select id from t where k = 'thirteen'))
where id = (select id from t where k = 'fourteen');
update public.customer_addresses set deleted_at = now(), deleted_by = 'd1c00000-0000-4000-8000-000000000001', delete_reason = 'Test'
where id = (select address_id from public.jobs where id = (select id from t where k = 'thirteen'));
select isnt(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'thirteen'), 'mobile', '9811177001')), 
  'error', 'gets a number nobody has');
select is((select count(*) from public.jobs j join public.jobs o on o.address_id = j.address_id
           where j.id = (select id from t where k = 'thirteen') and o.id = (select id from t where k = 'fourteen') and not o.is_number_pending),
  1::bigint, 'and both orders keep their address');

-- The same words and link as a saved address whose point was put right since: that one is used, with its point.
insert into t values ('fifteen', pg_temp.bare('Quick Fifteen')), ('sixteen', pg_temp.bare('Quick Sixteen')), ('seventeen', pg_temp.bare('Quick Seventeen'));
select is(pg_temp.new_address('fifteen', '10 Same Lane', '{"map_link": "https://www.google.com/maps?q=9.950000,76.250000"}'), 'ok', 'an address with a link');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'fifteen'), 'mobile', '9811100002'));
do $$ begin
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.951, longitude = 76.251, location_source = 'customer_link'
  where id = (select address_id from public.jobs where id = (select id from t where k = 'fifteen'));
  perform set_config('app.locate_point', '', true);
end $$;
select is(pg_temp.new_address('sixteen', '10 Same Lane', '{"map_link": "https://www.google.com/maps?q=9.950000,76.250000"}'), 'ok', 'the same again');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'sixteen'), 'mobile', '9811100002'));
select is((select address_id from public.jobs where id = (select id from t where k = 'sixteen')),
  (select address_id from public.jobs where id = (select id from t where k = 'fifteen')), 'uses the saved address with the better point');
-- The same when the desk put the point right with another pasted link.
do $$ begin
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.99, longitude = 76.29, location_source = 'map_link'
  where id = (select address_id from public.jobs where id = (select id from t where k = 'fifteen'));
  perform set_config('app.locate_point', '', true);
end $$;
insert into t values ('desk again', pg_temp.bare('Quick Desk again'));
select is(pg_temp.new_address('desk again', '10 Same Lane', '{"map_link": "https://www.google.com/maps?q=9.950000,76.250000"}'), 'ok', 'once more the same');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'desk again'), 'mobile', '9811100002'));
select is((select address_id from public.jobs where id = (select id from t where k = 'desk again')),
  (select address_id from public.jobs where id = (select id from t where k = 'fifteen')), 'uses the address as the desk put it right');
-- Typed without the link: the order takes the saved address and its link.
select is(pg_temp.new_address('seventeen', '10 Same Lane'), 'ok', 'the same words without the link');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'seventeen'), 'mobile', '9811100002'));
select is(pg_temp.location('seventeen'), 'map_link https://www.google.com/maps?q=9.950000,76.250000', 'gives the order the saved link');

-- A location link whose order ends up without its address stops; one that was already used is history.
insert into t values ('eighteen', pg_temp.bare('Quick Eighteen')), ('nineteen', pg_temp.bare('Quick Nineteen'));
select is(pg_temp.new_address('eighteen', '11 Gone Lane'), 'ok', 'an address with an open location link');
select pg_temp.sent('eighteen');
update public.customer_addresses set deleted_at = now(), deleted_by = 'd1c00000-0000-4000-8000-000000000001', delete_reason = 'Test'
where id = (select address_id from public.jobs where id = (select id from t where k = 'eighteen'));
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'eighteen'), 'mobile', '9811100002'));
select ok((select revoked_at is not null from public.location_requests where job_id = (select id from t where k = 'eighteen')),
  'the link stops when the deleted address does not go along');
select is(pg_temp.new_address('nineteen', '12 Used Lane'), 'ok', 'an address whose link was used');
select pg_temp.sent('nineteen');
update public.location_requests set use_count = max_uses where job_id = (select id from t where k = 'nineteen');
insert into t select 'nineteen before', address_id from public.jobs where id = (select id from t where k = 'nineteen');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'nineteen'), 'mobile', '9811100002'));
select is((select address_id from public.location_requests where job_id = (select id from t where k = 'nineteen')),
  (select id from t where k = 'nineteen before'), 'a used link keeps the address it was answered for');

-- "Comes on WhatsApp" says how the driver finds the place: an address does not take it away.
insert into t values ('whats', pg_temp.bare('Quick Whats')), ('whats known', pg_temp.bare('Quick Whats known'));
create function pg_temp.kind(p_k text, p_kind text) returns void language plpgsql as $$ begin
  update public.jobs set is_pending_lead = true, stage_id = null where id = (select id from t where k = p_k);
  update public.jobs set location_kind = p_kind where id = (select id from t where k = p_k);
  update public.jobs j set is_pending_lead = false, stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'new' order by s.sort_order limit 1)
  where id = (select id from t where k = p_k);
end $$;
select pg_temp.kind('whats', 'whatsapp'), pg_temp.kind('whats known', 'whatsapp');
select is(pg_temp.location('whats'), 'whatsapp -', 'an order whose location comes on WhatsApp');
select is(pg_temp.new_address('whats', '1 Whats Road'), 'ok', 'gets its first address');
select is(pg_temp.location('whats'), 'whatsapp -', 'and still says so');
select is(pg_temp.new_address('whats', '2 Whats Road'), 'ok', 'a real move');
select is(pg_temp.location('whats'), 'typed -', 'does not');
select is(pg_temp.new_address('whats known', '10 Same Lane'), 'ok', 'the address of a known customer, saved there with a link');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'whats known'), 'mobile', '9811100002'));
select is(pg_temp.location('whats known'), 'whatsapp -', 'the number does not put the older link in its place');

-- The window was open while somebody else changed the order: nothing is overwritten unseen.
insert into t values ('stale', pg_temp.bare('Quick Stale', 'https://www.google.com/maps?q=9.970000,76.270000'));
create function pg_temp.seen(p_k text, p_patch jsonb, p_seen jsonb) returns text language sql as $$
  select pg_temp.door('d1c00000-0000-4000-8000-000000000003', 'update_job_request', jsonb_build_object('job_id', (select id from t where k = p_k),
    'patch', p_patch || jsonb_build_object('seen', p_seen))) $$;
select is(pg_temp.seen('stale', '{"new_address": {"address_text": "1 A Road", "pin_code": "682001"}}',
  '{"needs_text": "Quick entry", "requested_window": null, "address_id": null}'), 'ok', 'the first one adds the address');
select is(pg_temp.seen('stale', '{"new_address": {"address_text": "2 B Road", "pin_code": "682001"}}',
  '{"needs_text": "Quick entry", "requested_window": null, "address_id": null}'), 'error request_changed', 'the second one, who saw no address, is told');
select is((select a.address_text || ' ' || j.location_link from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'stale')), '1 A Road https://www.google.com/maps?q=9.970000,76.270000', 'and nothing is lost');
select is((select count(*) from public.customer_addresses a join public.jobs j on j.customer_id = a.customer_id where j.id = (select id from t where k = 'stale')),
  1::bigint, 'nor left behind');
select is(pg_temp.seen('stale', '{"requested_window": "4 to 6 PM"}',
  '{"needs_text": "Quick entry", "requested_window": null, "address_id": null}'), 'ok', 'a part nobody else touched is saved');
select is(pg_temp.seen('stale', '{"requested_window": "8 PM"}', '{"requested_window": null}'), 'error request_changed', 'not over a newer time window');
select is(pg_temp.seen('stale', '{"new_address": {"address_text": "1 A Road", "pin_code": "682001", "landmark": "Near temple"}}',
  jsonb_build_object('address_id', (select address_id from public.jobs where id = (select id from t where k = 'stale')), 'landmark', 'Blue gate')),
  'error request_changed', 'nor over a landmark that is not the one that was shown');
select is(pg_temp.seen('stale', '{"needs_text": "Three"}', '{"needs_text": "Something else"}'), 'error request_changed', 'nor over newer words');
select is(pg_temp.seen('stale', jsonb_build_object('requested_on', app.tenant_today(:tenant_a) + 2), jsonb_build_object('requested_on', app.tenant_today(:tenant_a) - 1)),
  'error request_changed', 'nor over a newer day');

-- The same address typed again with a landmark is the same place: its point and link stay.
insert into t values ('same place', pg_temp.bare('Quick Same place'));
select is(pg_temp.new_address('same place', '6 Ret Road', '{"map_link": "https://www.google.com/maps?q=9.950000,76.250000"}'), 'ok', 'an address with a link');
do $$ begin
  perform set_config('app.locate_point', 'on', true);
  update public.customer_addresses set latitude = 9.91, longitude = 76.21, location_source = 'customer_link'
  where id = (select address_id from public.jobs where id = (select id from t where k = 'same place'));
  perform set_config('app.locate_point', '', true);
end $$;
select pg_temp.sent('same place');
select is(pg_temp.new_address('same place', ' 6 ret road ', '{"landmark": "Blue gate"}'), 'ok', 'typed again with a landmark');
select is((select a.landmark || ' ' || a.location_source || ' ' || a.latitude || ' ' || j.location_kind from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'same place')), 'Blue gate customer_link 9.910000 map_link', 'the point and the link stay');
select is((select count(*) from public.customer_addresses a join public.jobs j on j.customer_id = a.customer_id where j.id = (select id from t where k = 'same place')),
  1::bigint, 'the address is not saved twice');
select ok((select revoked_at is null from public.location_requests where job_id = (select id from t where k = 'same place')), 'and an open location link stays open');
select is(pg_temp.new_address('same place', '6 Ret Road'), 'ok', 'and once more without one');
select is((select a.landmark || ' ' || a.location_source from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'same place')), 'Blue gate customer_link', 'nothing changes');
insert into t select 'blue gate', address_id from public.jobs where id = (select id from t where k = 'same place');
select is(pg_temp.new_address('same place', '6 Ret Road', '{"landmark": "Near temple"}'), 'ok', 'with another landmark it is another place');
select is((select a.landmark || ' / ' || b.landmark || ' / ' || a.location_source from public.jobs j join public.customer_addresses a on a.id = j.address_id, public.customer_addresses b
           where j.id = (select id from t where k = 'same place') and b.id = (select id from t where k = 'blue gate')), 'Near temple / Blue gate / pincode_centre',
  'saved beside the first one, whose words and point stay');
select is(pg_temp.new_address('same place', '6 Ret Road', '{"map_link": "https://www.google.com/maps?q=9.990000,76.290000"}'), 'ok', 'with another map link');
select is(pg_temp.location('same place'), 'map_link https://www.google.com/maps?q=9.990000,76.290000', 'the order takes the new link');

-- An old one-line address whose code does not fit goes along too.
insert into t values ('one line', pg_temp.bare('Quick One line'));
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'one line'), 'patch',
  '{"new_address": {"address_text": "5 Old Road", "pin_code": "1234"}}'::jsonb)), 'ok', 'a one-line address whose code does not fit the country');
select pg_temp.sent('one line');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'one line'), 'mobile', '9811100002'));
select is((select a.address_text from public.jobs j join public.customer_addresses a on a.id = j.address_id and a.customer_id = j.customer_id
           where j.id = (select id from t where k = 'one line')), '5 Old Road, 1234', 'goes along with the number');
select ok((select r.revoked_at is null and r.address_id = j.address_id from public.location_requests r join public.jobs j on j.id = r.job_id
           where j.id = (select id from t where k = 'one line')), 'with its open location link');

-- A known customer's address with more words on the order: a copy, with the exact point already known for the place.
insert into t values ('more words', pg_temp.bare('Quick More words')), ('other name', pg_temp.bare('Quick Other name'));
select is(pg_temp.new_address('more words', '10 Same Lane', '{"landmark": "Blue gate"}'), 'ok', 'a landmark the saved address does not have');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'more words'), 'mobile', '9811100002'));
select is((select a.landmark || ' ' || a.latitude || ' ' || a.location_source from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'more words')), 'Blue gate 9.990000 map_link', 'is kept, with the saved exact point');
-- Another landmark is another place: its exact point is not taken.
insert into t values ('other mark', pg_temp.bare('Quick Other mark'));
select is(pg_temp.new_address('other mark', '6 Mark Road', '{"landmark": "Near temple", "map_link": "https://www.google.com/maps?q=9.911000,76.211000"}'), 'ok', 'a saved place by the temple');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'other mark'), 'mobile', '9811100002'));
insert into t values ('school', pg_temp.bare('Quick School')), ('no mark', pg_temp.bare('Quick No mark'));
select is(pg_temp.new_address('school', '6 Mark Road', '{"landmark": "Near school"}'), 'ok', 'the same words by the school');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'school'), 'mobile', '9811100002'));
select is((select a.landmark || ' ' || a.location_source from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'school')), 'Near school pincode_centre', 'do not get the point of the temple');
select is(pg_temp.new_address('no mark', '6 Mark Road'), 'ok', 'the same words with no landmark');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'no mark'), 'mobile', '9811100002'));
select is((select coalesce(a.landmark, '-') || ' ' || a.location_source from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'no mark')), '- pincode_centre', 'are not guessed to be one of the two');

-- A place with a landmark and a plain one are two places: the plain words are the plain one.
insert into t values ('plain a', pg_temp.bare('Quick Plain a')), ('plain b', pg_temp.bare('Quick Plain b')), ('plain c', pg_temp.bare('Quick Plain c'));
select is(pg_temp.new_address('plain a', '7 Plain Road'), 'ok', 'a plain place');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'plain a'), 'mobile', '9811100002'));
select is(pg_temp.new_address('plain b', '7 Plain Road', '{"landmark": "Temple", "map_link": "https://www.google.com/maps?q=9.911000,76.211000"}'), 'ok', 'one by the temple');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'plain b'), 'mobile', '9811100002'));
select is(pg_temp.new_address('plain c', '7 Plain Road'), 'ok', 'the plain words again');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'plain c'), 'mobile', '9811100002'));
select is((select address_id from public.jobs where id = (select id from t where k = 'plain c')),
  (select address_id from public.jobs where id = (select id from t where k = 'plain a')), 'are the plain place, not the temple');

-- A link given for the order is not written on a saved address that was only picked.
insert into t values ('picked', pg_temp.bare('Quick Picked', 'https://www.google.com/maps?q=9.970000,76.270000'));
select pg_temp.place('picked', '9 Office Lane', null, null, null);
select is(pg_temp.door(:a_reception, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'picked'), 'patch',
  jsonb_build_object('address_id', (select id from t where k = 'picked address')))), 'ok', 'a saved address is picked for an order with a link');
select is((select j.location_link || ' ' || coalesce(a.map_link, '-') from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'picked')), 'https://www.google.com/maps?q=9.970000,76.270000 -', 'the link stays with the order alone');

-- The driver's page says whose point it is: the centre of a pin code never comes before the customer's link.
select ok(pg_get_functiondef('public.field_job(uuid)'::regprocedure) like '%''location_source'', a.location_source%', 'the phone knows where the point came from');

select is(pg_temp.new_address('other name', '10 Same Lane', '{"label": "other", "label_text": "Mother flat"}'), 'ok', 'a name the saved address does not have');
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'other name'), 'mobile', '9811100002'));
select is((select a.label_text from public.jobs j join public.customer_addresses a on a.id = j.address_id
           where j.id = (select id from t where k = 'other name')), 'Mother flat', 'is kept as well');

-- The map link of an address that was deleted is not given to the next address of the order.
insert into t values ('wrong lane', pg_temp.bare('Quick Wrong lane'));
select is(pg_temp.new_address('wrong lane', '1 Wrong Lane', '{"map_link": "https://www.google.com/maps?q=9.910000,76.210000"}'), 'ok', 'an address with a link');
update public.customer_addresses set deleted_at = now(), deleted_by = 'd1c00000-0000-4000-8000-000000000001', delete_reason = 'Customer moved'
where id = (select address_id from public.jobs where id = (select id from t where k = 'wrong lane'));
select pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id', (select id from t where k = 'wrong lane'), 'mobile', '9811100002'));
select is(pg_temp.location('wrong lane'), 'typed -', 'is deleted before the number is added: its link goes too');
select is(pg_temp.new_address('wrong lane', '99 Right Road'), 'ok', 'the right address');
select is((select pg_temp.location('wrong lane') || ' ' || coalesce(a.map_link, '-') || ' ' || a.location_source from public.jobs j
           join public.customer_addresses a on a.id = j.address_id where j.id = (select id from t where k = 'wrong lane')),
  'typed - - pincode_centre', 'has nothing of the deleted one, on the order or with the customer');

-- The order is completed while the window is open: its day stays, and the window says so instead of "saved".
insert into t values ('done now', pg_temp.bare('Quick Done now'));
update public.jobs set completed_at = now() where id = (select id from t where k = 'done now');
select is(pg_temp.door(:a_manager, 'update_job_request', jsonb_build_object('job_id', (select id from t where k = 'done now'), 'patch',
  jsonb_build_object('requested_on', app.tenant_today(:tenant_a) + 1, 'seen', jsonb_build_object('requested_on', app.tenant_today(:tenant_a))))),
  'error request_changed', 'a new day for an order that was completed meanwhile is refused');

select * from finish();
rollback;
