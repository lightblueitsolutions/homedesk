-- Standard v4.1 step 6: structured addresses (§12.5). DL-2700..DL-2716, cards TC-P9M6-01..04.
-- Covers: postal code names, patterns and state lists; existing branches and customer addresses
-- keep their old text as line 1; the branch save, company save, create_customer and first entry take
-- the parts and the database checks them by the one shared rule; older one-line writers still work;
-- the one-line text is written from the parts; anonymising empties the parts; the activity log
-- hides them; two-company separation; who may run the shared rule.
begin;
\ir _fixtures.psql

select plan(55);

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.54'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z0-9_]+(,[a-z0-9_]+)*$' then v_hint else v_state end;
end;
$$;

-- Runs a statement as a user; returns 'ok', the rule key (hint) or the error code.
create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^address_[a-z0-9_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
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
exception when others then
  perform set_config('role', 'none', true);
  raise;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- A valid new branch for tenant A, changed by p_extra.
create function pg_temp.branch(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object(
    'name', 'Address Test Branch', 'trade_name', 'Address Test', 'type_label', 'Branch',
    'address_line1', '1 Test Road', 'address_line2', 'Line two', 'city', 'Kochi', 'state_code', 'IN-KL',
    'country_code', 'in', 'postal_code', '682 016', 'phone', '4840000077',
    'workspace_ids', (select coalesce(jsonb_agg(w.id), '[]') from public.workspaces w
                      where w.tenant_id = 'd1000000-0000-4000-8000-000000000000' and w.is_active)) || p_extra
$$;

-- A full, valid company settings save for tenant A, changed by p_extra.
create function pg_temp.company(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object(
    'display_name', 'Test Company A', 'customer_label_singular', 'Customer', 'customer_label_plural', 'Customers',
    'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'idle_sign_out_minutes', 30,
    'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000,
    'cancellation_control', 'any_staff_with_reason',
    'support_name', 'Help Desk A', 'support_email', 'help@a.test', 'support_phone', '+919800000101',
    'country_code', 'IN', 'state_code', 'IN-KL', 'time_format', '24h', 'date_format', 'YYYY-MM-DD',
    'number_format', 'comma_dot') || p_extra
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:b_owner) as b_owner;
create temp table ids as
select (select id from public.customers where tenant_id = :tenant_a and status = 'active' order by created_at limit 1) as a_customer,
       (select id from public.customers where tenant_id = :tenant_b and status = 'active' order by created_at limit 1) as b_customer;
select set_config('request.jwt.claims', '', true);
grant select on s, ids to authenticated;

-- ---------------------------------------------------------------- reference lists (6)
select is((select string_agg(code || '=' || postal_label, ',' order by code) from public.region_countries
           where code in ('GB', 'IE', 'IN', 'US')), 'GB=postcode,IE=eircode,IN=pin_code,US=zip_code',
  'the postal code is named after the country (PIN code, ZIP code, Postcode, Eircode)');
select ok(not exists (select 1 from public.region_countries where postal_pattern is not null
                      and app.address_postal_normal(postal_example, code) !~ postal_pattern),
  'every country''s sample postal code fits its own pattern');
select is((select string_agg(code, ',' order by code) from public.region_countries where postal_pattern is null),
  'AE,QA', 'the countries without postal codes take none');
select is((select string_agg(country_code || '=' || n, ',' order by country_code)
           from (select country_code, count(*) n from public.region_states group by country_code) x),
  'AE=7,AU=8,CA=13,IN=36,MY=16,US=51', 'state lists: IN and AE from step 4, plus US, CA, AU and MY');
select ok(not exists (select 1 from public.region_countries c where c.has_states
                      and c.code not in (select country_code from public.region_states)),
  'every country whose addresses need a state has a list');
select ok(not has_function_privilege('anon', 'app.address_problem(text, text, text, text, text, text, text)', 'execute'),
  'signed-out visitors cannot run the address rule');

-- ---------------------------------------------------------------- existing rows (3)
select is((select count(*)::int from public.branches where address_line1 is null or country_code is null), 0,
  'every branch has line 1 and a country');
select is((select count(*)::int from public.branches where city is null and address_line1 is distinct from address), 0,
  'a branch saved before the parts keeps its whole old address as line 1, word for word');
select is((select count(*)::int from public.customer_addresses
           where erased_at is null and (address_line1 is null or country_code is null)), 0,
  'every customer address in use has line 1 and a country');

-- ---------------------------------------------------------------- branch save (9)
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch()), 'ok',
  'the Owner adds a branch with the address parts');
select is((select address || '|' || pin_code || '|' || country_code from public.branches where name = 'Address Test Branch'),
  '1 Test Road, Line two, Kochi, Kerala|682016|IN',
  'the one-line address is written from the parts; the PIN code is stored without its space');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "city": " "}')),
  'address_city_invalid', 'the city is required');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "address_line1": ""}')),
  'address_line1_invalid', 'line 1 is required');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "state_code": "US-NY"}')),
  'address_state_invalid', 'the state must be from the country''s list');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "state_code": null}')),
  'address_state_invalid', 'the state is required where the country has states');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "postal_code": "68201"}')),
  'address_postal_invalid', 'the postal code must fit the country''s pattern');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch('{"name": "B2", "country_code": "ZZ"}')),
  'address_country_invalid', 'the country must be on the list');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch(
    '{"name": "Dubai Branch", "country_code": "AE", "state_code": "AE-DU", "city": "Dubai", "postal_code": null}')),
  'ok', 'a country without postal codes takes none');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch(
    '{"name": "B3", "country_code": "AE", "state_code": "AE-DU", "city": "Dubai", "postal_code": "12345"}')),
  'address_postal_invalid', 'and refuses one');

-- ---------------------------------------------------------------- branch direct writes (3)
insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone)
values (:tenant_a, 'Old Writer Branch', 'Old Writer', '7 Old Street, Kochi', '682007', '4840000078');
select is((select address_line1 || '|' || coalesce(city, '-') || '|' || country_code from public.branches where name = 'Old Writer Branch'),
  '7 Old Street, Kochi|-|IN', 'an older one-line writer still works: the line is line 1, the company''s country');
select throws_ok($$ update public.branches set pin_code = 'ABC' where name = 'Old Writer Branch' $$, '23514',
  'Give a postal code in this country''s form.', 'a postal code on its own is still checked against the country');
update public.branches set address_line1 = '7 Old Street', city = 'Kochi', state_code = 'IN-KL' where name = 'Old Writer Branch';
select is((select address from public.branches where name = 'Old Writer Branch'), '7 Old Street, Kochi, Kerala',
  'giving the parts writes the one line again');

-- ---------------------------------------------------------------- customer addresses (10)
select is(pg_temp.try_as(:a_reception, $$ select public.create_customer('9811177701', 'Address Person', 'phone', null, null,
    'not_given', null, '{"label": "home", "address_line1": "4 New Road", "address_line3": "Block C", "city": "Kochi",
      "state_code": "IN-KL", "country_code": "IN", "pin_code": "682 016"}'::jsonb) $$), 'ok',
  'a new customer is added with the address parts');
select is((select a.address_text || '|' || a.pin_code || '|' || a.address_line3 from public.customer_addresses a
           join public.customers c on c.id = a.customer_id where c.name = 'Address Person'),
  '4 New Road, Block C, Kochi, Kerala|682016|Block C', 'its one line is written from the parts');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code)
    values (%L, %L, '5 Road', null, 'IN-KL', 'IN', '682016') $$, :tenant_a, (select a_customer from ids))),
  'address_city_invalid', 'a direct insert without a city is refused');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code)
    values (%L, %L, '5 Road', 'Kochi', 'IN-KL', 'IN', '1234') $$, :tenant_a, (select a_customer from ids))),
  'address_postal_invalid', 'and one with a wrong PIN code');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_text, pin_code) values (%L, %L, '6 Old Lane, Kochi', '682006') $$,
    :tenant_a, (select a_customer from ids))), 'ok',
  'an older one-line writer (booking page, AI connector, import) still works');
select is((select address_line1 || '|' || coalesce(city, '-') || '|' || country_code from public.customer_addresses
           where address_text = '6 Old Lane, Kochi'), '6 Old Lane, Kochi|-|IN',
  'its line becomes line 1, in the company''s country');
select is(pg_temp.try_as(:a_reception, $$ update public.customer_addresses set address_line1 = '6 Old Lane', city = 'Kochi',
    state_code = 'IN-KL' where address_text = '6 Old Lane, Kochi' $$), 'ok', 'editing it adds the city');
select is((select count(*)::int from public.customer_addresses where address_text = '6 Old Lane, Kochi, Kerala'), 1,
  'and the one line follows the parts');
select is(pg_temp.try_as(:a_reception, $$ update public.customer_addresses set city = ''
    where address_text = '6 Old Lane, Kochi, Kerala' $$), 'address_city_invalid', 'the city cannot be emptied again');
select is(pg_temp.try_as(:a_reception, $$ update public.customer_addresses set address_text = '6 Old Lane'
    where address_text = '6 Old Lane, Kochi, Kerala' $$), 'address_line1_invalid',
  'an address kept in parts cannot be overwritten by one line (its parts would be lost)');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_text, pin_code) values (%L, %L, '11 Bad Pin Lane', '12345') $$,
    :tenant_a, (select a_customer from ids))), 'ok',
  'a one-line writer whose postal code does not fit the country is not refused (the booking page cannot show it)');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_text) values (%L, %L, '12 No Pin Lane') $$,
    :tenant_a, (select a_customer from ids))), 'address_postal_invalid',
  'but a one-line address with no postal code is refused where the country uses one, as before');
select is((select address_text || '|' || address_line1 || '|' || coalesce(pin_code, '-') from public.customer_addresses
           where address_line1 like '11 Bad Pin Lane%'), '11 Bad Pin Lane, 12345|11 Bad Pin Lane, 12345|-',
  'the unfitting postal code is kept in the text and the postal code stays empty');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_line1, address_line2, address_line3, city, state_code, country_code, pin_code)
    values (%L, %L, repeat('a', 120), repeat('b', 120), repeat('c', 120), repeat('d', 80), 'IN-KL', 'IN', '682016') $$,
    :tenant_a, (select a_customer from ids))), 'ok', 'the longest parts still make a one-line address that fits');
select ok(not exists (select 1 from public.activity_log l where l.record_type = 'address'
                      and (l.new_values::text like '%Block C%' or l.new_values::text like '%4 New Road%')),
  'the activity log does not show what the address says');
select ok(not exists (select 1 from public.activity_log l where l.record_type = 'address' and l.new_values ? 'country_code'),
  'nor its country');

-- ---------------------------------------------------------------- customer import (2)
select is(pg_temp.value_as(:a_owner, $$ select (public.import_customers(
    '[{"mobile": "9811177702", "name": "Import Person", "address": "1 Import Road", "pin_code": "682 010"}]'::jsonb, true)
    -> 'errors')::text $$), '[]', 'the import takes a postal code in the company country''s form (spaces allowed)');
select is(pg_temp.value_as(:a_owner, $$ select (public.import_customers(
    '[{"mobile": "9811177702", "name": "Import Person", "address": "1 Import Road", "pin_code": "1234"}]'::jsonb, true)
    -> 'errors' -> 0 ->> 'message') $$), 'An address needs a valid PIN code.',
  'and refuses one that does not fit, naming the country''s postal code');

-- ---------------------------------------------------------------- first entry and anonymising (3)
create temp table entry as select app.jobs_address_for_entry(:tenant_a,
    (select a_customer from ids), null, '{"address_line1": "8 Entry Road", "city": "Kochi", "state_code": "IN-KL",
      "country_code": "IN", "pin_code": "682008"}'::jsonb) as id;
select is((select a.address_text || '|' || a.city from public.customer_addresses a join entry e on e.id = a.id),
  '8 Entry Road, Kochi, Kerala|Kochi', 'a first entry''s new address keeps the parts');
update public.customer_addresses set address_text = 'Removed', label_text = null, map_link = null, landmark = null,
  pin_code = null, latitude = null, longitude = null, location_source = null, is_default = false, erased_at = now()
where address_text = '8 Entry Road, Kochi, Kerala';
select is((select count(*)::int from public.customer_addresses where erased_at is not null and address_text = 'Removed'
           and coalesce(address_line1, address_line2, address_line3, city, state_code, country_code) is not null), 0,
  'anonymising empties every part of the address');
select ok(exists (select 1 from public.customer_addresses where address_text = 'Removed' and erased_at is not null),
  'the erased address row stays (never hard-deleted)');

-- ---------------------------------------------------------------- company registered address (5)
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.company()), 'ok',
  'company settings save without a registered address while none was given');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.company(
    '{"registered_address_line1": "1 Head Office Road", "registered_city": "Kochi", "registered_state_code": "IN-KL",
      "registered_country_code": "IN", "registered_postal_code": "682 001"}')), 'ok', 'the Owner gives the registered address');
select is((select address_line1 || '|' || address_postal_code from public.tenant_settings where tenant_id = :tenant_a),
  '1 Head Office Road|682001', 'it is stored by its parts');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.company()), 'address_line1_invalid',
  'once given, it can be changed but not removed');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.company(
    '{"registered_address_line1": "1 Head Office Road", "registered_city": "Kochi", "registered_state_code": "IN-KL",
      "registered_country_code": "IN", "registered_postal_code": "68200"}')), 'address_postal_invalid',
  'and its postal code is checked like every address');

-- ---------------------------------------------------------------- two companies (4)
select is(pg_temp.value_as(:a_owner, format($$ select count(*)::text from public.branches where tenant_id = %L $$, :tenant_b)), '0',
  'company A cannot read company B''s branch addresses');
select is(pg_temp.try_as(:a_reception, format($$ insert into public.customer_addresses
    (tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code)
    values (%L, %L, '9 Road', 'Kochi', 'IN-KL', 'IN', '682016') $$, :tenant_b, (select b_customer from ids))),
  '42501', 'company A cannot add an address to company B''s customer');
select is(pg_temp.door((select owner from s), 'save_branch', pg_temp.branch(jsonb_build_object('branch_id', :b_branch))),
  'not_allowed', 'company A''s Owner cannot change company B''s branch address');
select is((select count(*)::int from public.customer_addresses a where a.tenant_id = :tenant_b and a.address_line1 = '9 Road'), 0,
  'nothing was written to company B');

-- ---------------------------------------------------------------- reads of the parts (3)
select is(pg_temp.value_as(:a_reception, $$ select city from public.customer_addresses where address_line1 = '4 New Road' $$),
  'Kochi', 'staff who see the customer read the address parts');
select is(pg_temp.value_as(:a_field1, $$ select count(*)::text from public.customer_addresses where address_line1 = '4 New Road' $$),
  '0', 'field staff see no address of a customer they have no job for');
select is(pg_temp.value_as(:b_owner, $$ select count(*)::text from public.customer_addresses where address_line1 = '4 New Road' $$),
  '0', 'company B sees none of company A''s addresses');

select * from finish();
rollback;
