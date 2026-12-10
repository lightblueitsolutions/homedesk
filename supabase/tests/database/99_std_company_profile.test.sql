-- Standard v4.1 step 4: company profile and regional settings (§2.3, §2.4). DL-2340..DL-2348,
-- cards TC-P4M54-01..03.
-- Covers: the country and state lists (read-only reference data), existing and new companies get a
-- country and formats, the Owner's save requires the support contact and checks country, state and
-- formats, only the Owner saves, direct updates obey the same rules, the support contact cannot be
-- emptied, the super-admin-only fields stay so, two-company separation, and the server-only
-- support-contact read for email footers.
begin;
\ir _fixtures.psql

select plan(57);

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.54'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate;
  return v_state;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- A full, valid company settings save for tenant A, changed by p_extra.
create function pg_temp.args(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object(
    'display_name', 'Test Company A', 'customer_label_singular', 'Customer', 'customer_label_plural', 'Customers',
    'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'idle_sign_out_minutes', 30,
    'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000,
    'cancellation_control', 'any_staff_with_reason',
    'support_name', 'Help Desk A', 'support_email', 'Help@A.test', 'support_phone', '+919800000101',
    'country_code', 'IN', 'state_code', 'IN-KL', 'time_format', '24h', 'date_format', 'YYYY-MM-DD',
    'number_format', 'comma_dot') || p_extra
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- reference lists (7)
select ok(not has_table_privilege('anon', 'public.region_countries', 'select')
          and not has_table_privilege('anon', 'public.region_states', 'select'),
  'signed-out visitors cannot read the country or state lists');
select ok((select count(*) from public.region_countries) >= 30, 'the country list is filled');
select is((select count(*)::int from public.region_states where country_code = 'IN'), 36,
  'India has its 36 states and union territories (ISO 3166-2:IN)');
select ok(exists (select 1 from public.region_states where code = 'IN-TS')
          and not exists (select 1 from public.region_states where code in ('IN-TG', 'IN-OR', 'IN-CT', 'IN-UT')),
  'the 2023 codes are used (IN-TS, IN-OD, IN-CG, IN-UK), not the old ones');
select ok(not exists (select 1 from public.region_countries c
                      where not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = c.time_zone)),
  'every country''s usual time zone is a real one');
select pg_temp.login_as(:a_reception);
set local role authenticated;
select ok((select count(*) from public.region_countries) >= 30, 'any signed-in person reads the country list');
select is(pg_temp.try($$ update public.region_countries set time_format = '24h' where code = 'IN' $$), '42501',
  'and cannot change it');
reset role;

-- ---------------------------------------------------------------- existing companies (3)
select is((select country_code || ' ' || time_format || ' ' || date_format || ' ' || number_format
           from public.tenant_settings where tenant_id = :tenant_a),
  'IN 12h DD/MM/YYYY indian', 'an existing +91 company was given India and India''s usual formats');
select ok((select state_code is null and support_name is null and support_email is null and support_phone is null
           from public.tenant_settings where tenant_id = :tenant_a),
  'state and support contact start empty: nothing is invented');
select is((select is_nullable from information_schema.columns
           where table_schema = 'public' and table_name = 'tenant_settings' and column_name = 'country_code'),
  'NO', 'no company can be without a country (standard 2.4)');

-- ---------------------------------------------------------------- new companies (4)
select app.create_tenant('f5000000-0000-4000-8000-000000000001', 'Gulf Test LLC', 'Gulf Test', 'AED', 'Asia/Dubai', '+971');
select is((select country_code || ' ' || time_format || ' ' || date_format || ' ' || number_format
           from public.tenant_settings where tenant_id = 'f5000000-0000-4000-8000-000000000001'),
  'AE 12h DD/MM/YYYY comma_dot', 'a new +971 company gets the UAE and its usual formats');
select app.create_tenant('f5000000-0000-4000-8000-000000000002', 'North Test Inc', 'North Test', 'USD', 'America/New_York', '+1');
select is((select country_code || ' ' || date_format from public.tenant_settings
           where tenant_id = 'f5000000-0000-4000-8000-000000000002'),
  'US MM/DD/YYYY', 'a shared phone code (+1) gives the first country listed for it');
select is(pg_temp.try($$ select app.create_tenant('f5000000-0000-4000-8000-000000000003', 'Nowhere Ltd', 'Nowhere',
                                                    'XXX', 'UTC', '+999') $$), '23502',
  'a phone code with no country on the list is refused, never guessed');
insert into public.tenants (id, legal_name, display_name) values ('f5000000-0000-4000-8000-000000000004', 'Given Ltd', 'Given');
insert into public.tenant_settings (tenant_id, currency_code, time_zone, phone_country_code, country_code, time_format)
values ('f5000000-0000-4000-8000-000000000004', 'INR', 'Asia/Kolkata', '+91', 'GB', '12h');
select is((select country_code || ' ' || time_format || ' ' || date_format from public.tenant_settings
           where tenant_id = 'f5000000-0000-4000-8000-000000000004'),
  'GB 12h DD/MM/YYYY', 'a given country and format are kept; only the missing ones are filled');

-- ---------------------------------------------------------------- the Owner's save (12)
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args()), 'ok',
  'the Owner saves the support contact and formats');
select is((select support_name || '|' || support_email || '|' || support_phone || '|' || country_code || '|' ||
                  state_code || '|' || time_format || '|' || date_format || '|' || number_format
           from public.tenant_settings where tenant_id = :tenant_a),
  'Help Desk A|help@a.test|+919800000101|IN|IN-KL|24h|YYYY-MM-DD|comma_dot', 'all are stored (email in lower case)');
select is((select l.new_values ->> 'support_name' from public.activity_log l
           where l.tenant_id = :tenant_a and l.record_type = 'tenant_settings' and l.new_values ? 'support_name'
           order by l.created_at desc limit 1),
  'Help Desk A', 'the change is in the activity log');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"support_name": " "}')),
  'support_name_invalid', 'the support name is required');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"support_email": "not-an-email"}')),
  'support_email_invalid', 'the support email must be valid');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"support_phone": "9800000101"}')),
  'support_phone_invalid', 'the support number needs its country code');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"country_code": "XX"}')),
  'country_invalid', 'a country not on the list is refused');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"state_code": "Kerala"}')),
  'state_invalid', 'for a country with a state list, the state must come from it');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"state_code": "AE-DU"}')),
  'state_invalid', 'another country''s state is refused');
select is(pg_temp.door((select owner from s), 'save_company_settings',
                       pg_temp.args('{"country_code": "GB", "state_code": "Greater London"}')),
  'ok', 'a country without a list takes the state as text');
select is(pg_temp.door((select owner from s), 'save_company_settings',
                       pg_temp.args('{"country_code": "GB", "state_code": "X"}')),
  'state_invalid', 'a one-letter state is refused with a plain message');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"date_format": "DD/MM/YY"}')),
  'format_invalid', 'a date format not on the list is refused');
select is(pg_temp.door((select owner from s), 'save_company_settings', pg_temp.args('{"time_format": "am_pm"}')),
  'format_invalid', 'a time format not on the list is refused');

-- ---------------------------------------------------------------- who may save (4)
select is(pg_temp.door((select manager from s), 'save_company_settings', pg_temp.args('{"support_name": "Mine"}')),
  'not_allowed', 'a branch manager cannot change the support contact');
select is(pg_temp.door((select b_owner from s), 'save_company_settings',
                       pg_temp.args('{"display_name": "Separation Test", "support_name": "B help"}')),
  'ok', 'the other company''s Owner saves their own');
select is((select support_name from public.tenant_settings where tenant_id = :tenant_a), 'Help Desk A',
  'and company A''s support contact is untouched');
select is((select support_name from public.tenant_settings where tenant_id = :tenant_b), 'B help',
  'company B has its own');

-- ---------------------------------------------------------------- direct updates follow the same rules (10)
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is(pg_temp.try($$ update public.tenant_settings set support_name = null, support_email = null, support_phone = null
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'the Owner cannot empty the support contact once given');
select is(pg_temp.try($$ update public.tenant_settings set support_phone = null
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'nor one part of it');
select is(pg_temp.try($$ update public.tenant_settings set support_phone = '98000 00101'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'a support number without + and country code is refused');
select is(pg_temp.try($$ update public.tenant_settings set country_code = 'IN', state_code = 'IN-XX'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'a state not on the country''s list is refused');
select is(pg_temp.try($$ update public.tenant_settings set time_format = '25h'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'a time format not on the list is refused');
select is(pg_temp.try($$ update public.tenant_settings set number_format = 'roman'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514',
  'a number format not on the list is refused');
select is(pg_temp.try($$ update public.tenant_settings set country_code = 'ZZ'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23503',
  'a country not on the list is refused');
update public.tenant_settings set country_code = 'AE' where tenant_id = :tenant_a;
select is((select country_code || ' ' || coalesce(state_code, '(none)') from public.tenant_settings where tenant_id = :tenant_a),
  'AE (none)', 'changing the country empties the old country''s state');
update public.tenant_settings set country_code = 'GB' where tenant_id = :tenant_a;
update public.tenant_settings set time_format = null, date_format = null where tenant_id = :tenant_a;
select is((select country_code || ' ' || time_format || ' ' || date_format from public.tenant_settings
           where tenant_id = :tenant_a),
  'GB 24h DD/MM/YYYY', 'emptying a format puts back the country''s usual one, never leaves it empty');
select is(pg_temp.try($$ update public.tenant_settings set time_zone = 'UTC'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '42501',
  'the time zone still stays with the HomeDesk super admin');
select is(pg_temp.try($$ update public.tenant_settings set phone_country_code = '+44'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '42501',
  'so does the phone country code');
reset role;

-- ---------------------------------------------------------------- other people (5)
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select support_name from public.tenant_settings where tenant_id = :tenant_a), 'Help Desk A',
  'every staff member reads their company''s support contact (help menu)');
select is((select count(*)::int from public.tenant_settings where tenant_id <> :tenant_a), 0,
  'and never another company''s');
update public.tenant_settings set support_name = 'Reception desk' where tenant_id = :tenant_a;
select is((select support_name from public.tenant_settings where tenant_id = :tenant_a), 'Help Desk A',
  'reception cannot change it');
reset role;
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is((select count(*)::int from public.tenant_settings where tenant_id = :tenant_a), 0,
  'another company''s Owner cannot read it');
update public.tenant_settings set support_name = 'Taken over' where tenant_id = :tenant_a;
reset role;
select is((select support_name from public.tenant_settings where tenant_id = :tenant_a), 'Help Desk A',
  'nor change it');

-- ---------------------------------------------------------------- support contact for email footers (7)
select ok(not has_function_privilege('authenticated', 'public.support_contact_for_user(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.support_contact_for_user(uuid)', 'execute'),
  'nobody signed in (or signed out) can call the footer read');
select ok(has_function_privilege('service_role', 'public.support_contact_for_user(uuid)', 'execute'),
  'the server can');
select is(public.support_contact_for_user(:a_reception) ->> 'email', 'help@a.test',
  'a company A person''s emails carry company A''s support contact');
select is(public.support_contact_for_user(:b_owner) ->> 'name', 'B help',
  'a company B person''s carry company B''s');
select is(public.support_contact_for_user(:super_admin), null, 'a HomeDesk super admin has no company footer');
select is(public.support_contact_for_user('f5000000-0000-4000-8000-0000000000ff'), null,
  'an unknown person has none');
select is(public.support_contact_for_user(:a_owner) ->> 'phone', '+919800000101', 'with the number');
select ok(not has_function_privilege('authenticated', 'public.support_contact_for_username(text)', 'execute')
          and not has_function_privilege('anon', 'public.support_contact_for_username(text)', 'execute'),
  'nobody signed in (or signed out) can call the username footer read');
select is(public.support_contact_for_username((select username from public.staff_profiles where user_id = :b_owner)) ->> 'name',
  'B help', 'code-only sign-in: the username gives that person''s own company''s contact');
select is(public.support_contact_for_username('no.such.person'), null, 'an unknown username gives nothing');

select * from finish();
rollback;
