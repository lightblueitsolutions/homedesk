-- Standard 6.1 §2.2, §2.5 (DL-3341..3343, DL-5613): company names are 2 to 120 characters; onboarding
-- makes the first location in the same step. The Organisation ID's rules: 99_console_identity.
begin;
\ir _fixtures.psql

select plan(17);

-- §2.2 -------------------------------------------------------------------------------------------
select throws_ok(format($$ update public.tenants set display_name = %L where id = %L $$, repeat('a', 121), :tenant_a),
  '23514', null, 'a company name over 120 characters is refused');
select lives_ok(format($$ update public.tenants set display_name = %L where id = %L $$, repeat('a', 120), :tenant_a),
  'a company name of 120 characters is kept');

-- §2.5 -------------------------------------------------------------------------------------------
create function pg_temp.onboard(p_values jsonb) returns jsonb
language plpgsql as $$
begin
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  return public.platform_onboard_tenant(
    (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '10.1.1.9', p_values);
end;
$$;

create temp table v as select jsonb_build_object(
  'request_key', 'cc000000-0000-4000-8000-000000000001', 'legal_name', 'Bright Water Private Limited',
  'display_name', 'Bright Water', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata',
  'phone_country_code', '+91', 'plan_key', 'core', 'billing_cycle', 'monthly', 'allowed_branches', 1,
  'paid_until', (current_date + 30)::text, 'owner_name', 'Rahul Nair', 'owner_mobile', '98470 55555',
  'owner_email', 'rahul@example.com', 'location_name', 'Kakkanad', 'location_address_line1', '4 Seaport Road',
  'location_city', 'Kochi', 'location_state', 'IN-KL', 'location_postal_code', '682 030') j;

select is(pg_temp.onboard((select j - 'location_address_line1' from v)) ->> 'outcome', 'location_address',
  'the first location needs an address');
select is(pg_temp.onboard((select j - 'location_state' from v)) ->> 'outcome', 'location_address',
  'in a country with a state list the first location needs a state from it');
select is(pg_temp.onboard((select j || jsonb_build_object('legal_name', repeat('b', 121)) from v)) ->> 'outcome', 'name',
  'onboarding refuses a name over 120 characters');
create temp table made as select pg_temp.onboard((select j from v)) as r;
select is((select r ->> 'outcome' from made), 'ok', 'onboarding with a first location works');
select is((select count(*) from public.branches b where b.tenant_id = (select (r ->> 'tenant_id')::uuid from made)),
  1::bigint, 'the company has exactly one location straight away');
select is((select row(b.name, b.city, b.state_code, b.phone, b.contact_email, b.country_code)::text
           from public.branches b where b.tenant_id = (select (r ->> 'tenant_id')::uuid from made)),
  row('Kakkanad', 'Kochi', 'IN-KL', '+919847055555', 'rahul@example.com', 'IN')::text,
  'its phone and contact email are the Super Admin''s, its country the company''s');
select ok((select b.branch_code ~ '^[A-Z0-9]{2,10}$' from public.branches b
           where b.tenant_id = (select (r ->> 'tenant_id')::uuid from made)), 'its ID filled itself');
select ok((select 'branch' = any (s.done_steps) from public.tenant_setup s
           where s.tenant_id = (select (r ->> 'tenant_id')::uuid from made)),
  'the setup wizard counts the location step as done');
select is((select row(s.support_name, s.support_email, s.support_phone)::text from public.tenant_settings s
           where s.tenant_id = (select (r ->> 'tenant_id')::uuid from made)),
  row('Rahul Nair', 'rahul@example.com', '+919847055555')::text,
  'the new company''s support contact starts as its Super Admin (§2.3)');

-- DL-5613: +1 is the phone code of two countries; the one chosen counts, with its own formats.
create temp table ca as select pg_temp.onboard((select j || '{"request_key": "cc000000-0000-4000-8000-000000000002",
  "legal_name": "Maple Home Care Inc", "display_name": "Maple", "currency_code": "CAD", "time_zone": "America/Toronto",
  "phone_country_code": "+1", "country_code": "CA", "owner_mobile": "4165550123", "owner_email": "maple@example.com",
  "location_state": "CA-ON", "location_city": "Toronto", "location_postal_code": "M5V 2T6"}' from v)) as r;
select is((select r ->> 'outcome' from ca), 'ok', 'a company in the second country with a phone code can be made');
select is((select row(s.country_code, s.date_format, b.country_code)::text from public.tenant_settings s join public.branches b using (tenant_id)
           where s.tenant_id = (select (r ->> 'tenant_id')::uuid from ca)),
  (select row(c.code, c.date_format, c.code)::text from public.region_countries c where c.code = 'CA'),
  'it and its first location are in the country chosen, in that country''s formats');
select is(pg_temp.onboard((select j || '{"request_key": "cc000000-0000-4000-8000-000000000003", "country_code": "CA",
  "owner_mobile": "9847055556", "owner_email": "other@example.com"}' from v)) ->> 'outcome', 'ok',
  'a country that does not go with the phone code is not used');

-- §2.5 (DL-3343): while the wizard is unfinished the Super Admin lands in it; others do not.
create function pg_temp.landing_as(p_user uuid) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select public.my_landing_path() into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
insert into public.tenant_setup (tenant_id) values (:tenant_a)
on conflict (tenant_id) do update set finished_at = null;
select is(pg_temp.landing_as(:a_owner), '/setup', 'an unfinished wizard is the Super Admin''s landing page');
select isnt(pg_temp.landing_as(:a_manager), '/setup', 'but not anyone else''s');
update public.tenant_setup set finished_at = now() where tenant_id = :tenant_a;
select isnt(pg_temp.landing_as(:a_owner), '/setup', 'once finished, the chosen landing page again');

select * from finish();
rollback;
