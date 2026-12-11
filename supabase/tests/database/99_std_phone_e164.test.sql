-- Standard v4.1 step 5: every phone number is a +country number (section 12.4 [NN]).
-- DL-2640..DL-2649, cards TC-P9M5-01..04.
-- Covers: the CHECK on all 12 phone columns, the helpers (is_e164, normalise_phone, phone_is_valid),
-- the safety-net trigger for writers that still send national digits, the data change (format only,
-- no activity log or notifications, triggers back on, re-runnable, stops when a number cannot
-- convert), the screens' saves, lookups and SMS with +country numbers, and two-company separation.
begin;
\ir _fixtures.psql

select plan(55);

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

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.admin_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                              '198.51.100.55'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- ------------------------------------------------------------------ the CHECK on every column
select is((select count(*)::int from app.phone_e164_columns() c
           where exists (select 1 from pg_constraint k
                         where k.conrelid = c.tbl and k.contype = 'c'
                           and pg_get_constraintdef(k.oid) like '%' || c.col || '%'
                           and pg_get_constraintdef(k.oid) like '%\\+[1-9][0-9]{6,14}$%')), 12,
  'all 12 phone columns have the +country number CHECK');
select is((select count(*)::int from app.phone_e164_columns() c join pg_constraint k on k.conrelid = c.tbl
           where k.contype = 'c' and pg_get_constraintdef(k.oid) ~ ('\(' || c.col || ' ~ ''\^\[0-9\]')), 0,
  'no national-digits CHECK is left on them');
select is(app.phone_e164_report(), '', 'every stored number is a +country number');
select is((select count(*)::int from public.customers where mobile !~ '^\+' or alternate_phone !~ '^\+'), 0,
  'the demo customers were converted');
select is((select phone from public.branches where id = :b_branch), '+914840000009',
  'the other company''s branch phone was converted with its own code');
select is(pg_temp.try($$ update public.branches set phone = '+12' where id = 'd1b00000-0000-4000-8000-000000000001' $$),
  '23514', 'the CHECK refuses a number that is too short');
select is(pg_temp.try($$ update public.staff_profiles set mobile = '+0919000000001' where id = 'd1c00000-0000-4000-8000-000000000001' $$),
  '23514', 'the CHECK refuses a number starting +0');

-- ------------------------------------------------------------------ helpers
select ok(app.is_e164('+919847012345') and not app.is_e164('9847012345') and not app.is_e164('+91 98470'),
  'is_e164 is the CHECK rule');
select is(app.normalise_phone('98470 12345', '+91'), '+919847012345', 'a national number takes the company code');
select is(app.normalise_phone('098470-12345', '+91'), '+919847012345', 'one trunk 0 is dropped');
select is(app.normalise_phone('0091 9847012345', '+91'), '+919847012345', '00 then the code is a whole number');
select is(app.normalise_phone('919847012345', '+91'), '+919847012345', 'older Indian data with the code but no +');
select is(app.normalise_phone('+44 7911 123456', '+91'), '+447911123456', 'a number from another country keeps its code');
select is(app.normalise_phone('971501234567', '+971'), '+971501234567', 'a UAE number with its code but no + is not doubled');
select is(app.normalise_phone('966512345678', '+966'), '+966512345678', 'a Saudi number with its code but no + is not doubled');
select is(app.normalise_phone('12015550123', '+1'), '+12015550123', 'a US number with its code but no + is not doubled');
select is(app.normalise_phone('050 123 4567', '+971'), '+971501234567', 'a UAE number with its trunk 0');
select is(app.normalise_phone('06 1234 5678', '+39'), '+390612345678', 'Italy keeps its 0');
select is(app.normalise_phone('   ', '+91'), null, 'nothing typed is null');
select is(app.normalise_phone('98470 12345', null), '9847012345', 'with no code known it is left for the CHECK to refuse');
select ok(app.phone_is_valid('+919847012345', '+91') and not app.phone_is_valid('+911847012345', '+91')
          and not app.phone_is_valid('+91984701234', '+91'), 'an Indian mobile keeps its 10-digit 6-9 rule');
select ok(app.phone_is_valid('+447911123456', '+91'), 'a number from another country is a valid number');
select ok(not app.phone_is_valid('+97112345', '+971') and app.phone_is_valid('+971501234567', '+971'),
  'a number of the company''s own country keeps the 6-digit national minimum');

-- ------------------------------------------------------------------ the safety-net trigger
insert into public.external_drivers (tenant_id, name, phone, vehicle_number)
values (:tenant_a, 'Trigger Driver', '90000 77701', 'KL 07 TT 0001');
select is((select phone from public.external_drivers where name = 'Trigger Driver'), '+919000077701',
  'a writer that sends national digits stores a +country number');
update public.tenant_settings set phone_country_code = '+971' where tenant_id = :tenant_b;
insert into public.external_drivers (tenant_id, name, phone, vehicle_number)
values (:tenant_b, 'Gulf Driver', '050 123 4567', 'DXB 12345');
select is((select phone from public.external_drivers where name = 'Gulf Driver'), '+971501234567',
  'each company''s own code is used');
update public.tenant_settings set phone_country_code = '+91' where tenant_id = :tenant_b;
insert into public.sms_log (tenant_id, event_key, to_mobile, body_shown, credits, segments, status, template_id, request_key)
select :tenant_a, t.event_key, '919811100001', 'x', 1, 1, 'queued', t.id, gen_random_uuid() from public.sms_templates t limit 1;
select is((select to_mobile from public.sms_log where to_mobile like '%9811100001' order by created_at desc limit 1),
  '+919811100001', 'the SMS log, which kept the code without +, gets the +');
select throws_ok(format($q$insert into public.sms_log (tenant_id, event_key, to_mobile, body_shown, credits, segments, status, template_id, request_key)
  select %L::uuid, t.event_key, '9811100001', 'x', 1, 1, 'queued', t.id, gen_random_uuid() from public.sms_templates t limit 1$q$, :tenant_a),
  '23514', null, 'bare national digits in the SMS log are refused, never given a guessed country');

-- ------------------------------------------------------------------ the data change (format only)
alter table public.staff_profiles drop constraint staff_profiles_mobile_e164;
alter table public.staff_profiles disable trigger a1_phone_e164;
update public.staff_profiles set mobile = '9000000031' where id = :a_field1;
update public.staff_profiles set mobile = '+919000000032' where id = :a_field2;
alter table public.staff_profiles enable trigger a1_phone_e164;
create temp table before_counts as
  select (select count(*) from public.activity_log) as acts, (select count(*) from public.notifications) as notes;
select is(app.phone_e164_report(), ' public.staff_profiles.mobile: 1;', 'the report lists a number left in national digits');
select is(app.phone_e164_convert('public.staff_profiles', 'mobile', 'tenant'), 1, 'only the national-digit row is converted');
select is((select mobile from public.staff_profiles where id = :a_field1), '+919000000031', 'converted with the company code');
select is((select mobile from public.staff_profiles where id = :a_field2), '+919000000032', 'a +country number is left as it is');
select is(app.phone_e164_convert('public.staff_profiles', 'mobile', 'tenant'), 0, 're-running changes nothing');
select is((select count(*) from public.activity_log), (select acts from before_counts),
  'the format change writes nothing to the activity log');
select is((select count(*) from public.notifications), (select notes from before_counts),
  'and sends no "your contact changed" notification');
select is((select count(*)::int from pg_trigger where tgrelid = 'public.staff_profiles'::regclass and not tgisinternal and tgenabled <> 'O'), 0,
  'every trigger is switched back on');
alter table public.staff_profiles disable trigger a1_phone_e164;
update public.staff_profiles set mobile = '12' where id = :a_field1;
alter table public.staff_profiles enable trigger a1_phone_e164;
select is(app.phone_e164_report() <> '', true, 'a number that cannot convert is reported, so the migration stops');
update public.staff_profiles set mobile = '+919000000031' where id = :a_field1;
alter table public.staff_profiles add constraint staff_profiles_mobile_e164 check (mobile ~ '^\+[1-9][0-9]{6,14}$');
select ok(not has_function_privilege('authenticated', 'app.phone_e164_convert(regclass, text, text)', 'execute')
          and not has_function_privilege('authenticated', 'app.phone_e164_report()', 'execute')
          and not has_function_privilege('anon', 'app.is_e164(text)', 'execute'),
  'nobody signed in can run the conversion; signed-out visitors cannot run the helpers');

-- ------------------------------------------------------------------ screens' saves
select is(pg_temp.door(:a_owner, 'save_staff', jsonb_build_object(
          'full_name', 'Phone Abroad', 'username', 'phone.abroad', 'mobile', '+44 7911 123456',
          'email', 'phone.abroad@test.invalid',
          'role_id', (select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist'),
          'branch_ids', jsonb_build_array(:a_branch_parent))), 'ok',
  'staff can have a number from another country');
select is((select mobile from public.staff_profiles where username = 'phone.abroad'), '+447911123456', 'stored with its own code');
select is(pg_temp.door(:a_owner, 'save_staff', jsonb_build_object(
          'full_name', 'Phone Wrong', 'username', 'phone.wrong', 'mobile', '18470 12345',
          'role_id', (select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist'),
          'branch_ids', jsonb_build_array(:a_branch_parent))), 'mobile_invalid',
  'an Indian mobile that breaks the 6-9 rule is refused');
select is(pg_temp.door(:a_owner, 'save_branch', (select jsonb_build_object(
          'branch_id', b.id, 'name', b.name, 'trade_name', b.trade_name, 'type_label', b.type_label,
          -- Standard 12.5 (step 6): a branch save sends the address parts.
          'address_line1', b.address_line1, 'city', coalesce(b.city, 'Kochi'), 'state_code', coalesce(b.state_code, 'IN-KL'),
          'country_code', b.country_code, 'postal_code', b.pin_code, 'phone', '0484 231 2345', 'is_active', true,
          'workspace_ids', (select coalesce(jsonb_agg(bw.workspace_id), '[]') from public.branch_workspaces bw where bw.branch_id = b.id))
          from public.branches b where b.id = :a_branch_parent)), 'ok', 'a branch landline is saved');
select is((select phone from public.branches where id = :a_branch_parent), '+914842312345', 'as a +country number');

-- ------------------------------------------------------------------ lookups and links
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((public.customer_by_mobile('98111 00001') ->> 'mobile'), '+919811100001',
  'finding a customer by the national number they say');
select is((public.customer_by_mobile('+91 98111 00001') ->> 'mobile'), '+919811100001', 'or by the whole number');
select is((select count(*)::int from public.find_customers('98111')), 3, 'a partial number finds by the start of the national part');
select is((select count(*)::int from public.find_customers('682020')), 1, 'a 6-digit PIN code still finds by address');
select is((select count(*)::int from public.find_customers('98')), 0, 'fewer than 3 digits finds nothing');
reset role;

select is(app.msg_whatsapp_number((select j from public.jobs j join public.customers c on c.id = j.customer_id
                                   where j.tenant_id = :tenant_a and c.mobile = '+919811100001' limit 1)),
  '919811100001', 'the WhatsApp number is the digits of the +country number, code once');
select is(app.sms_to_mobile(:tenant_a, '98111 00001'), '+919811100001', 'SMS goes to the +country number');
select is(pg_temp.try($$ select app.sms_to_mobile('d1000000-0000-4000-8000-000000000000', '+44 7911 123456') $$), '23514',
  'a number from another country cannot get an SMS');

-- ------------------------------------------------------------------ two-company separation
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*)::int from public.customers where mobile = '+919811100001'), 1,
  'the same +country number in the other company stays invisible');
select is(pg_temp.try(format($q$insert into public.external_drivers (tenant_id, name, phone, vehicle_number)
                                values (%L, 'Sneaky', '9000077702', 'KL 07 TT 0002')$q$, :tenant_b)), '42501',
  'a phone row for the other company is refused (the trigger looks nothing up for it)');
reset role;
select is((select count(*)::int from public.external_drivers where name = 'Sneaky'), 0, 'nothing was written');
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is((public.customer_by_mobile('9811100001') ->> 'id')::uuid,
  (select id from public.customers where tenant_id = 'e2000000-0000-4000-8000-000000000000' and mobile = '+919811100001'),
  'the other company finds only its own customer with that number');
reset role;
select is((select count(*)::int from public.customers where mobile = '+919811100001'), 2,
  'one customer in each company with the same +country number');

select * from finish();
rollback;
