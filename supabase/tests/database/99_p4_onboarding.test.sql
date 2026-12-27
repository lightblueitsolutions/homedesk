-- Phase 4 steps 4 and 5 (P4-M3): hidden onboarding with the Owner's set-up link, and the setup
-- wizard's saved progress. Cards TC-P4M3-01 to TC-P4M3-04.
begin;
\ir _fixtures.psql

select plan(35);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

create function pg_temp.onboard(p_user uuid, p_values jsonb) returns jsonb
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as(p_user);
  return public.platform_onboard_tenant(pg_temp.sid(), '10.1.1.1', p_values);
end;
$$;

create function pg_temp.mark(p_user uuid, p_step text, p_action text) returns text
language plpgsql as $$
declare v text;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  begin
    v := public.setup_wizard_mark(pg_temp.sid(), '10.1.1.2', p_step, p_action) ->> 'outcome';
  exception when others then v := sqlstate;
  end;
  return v;
end;
$$;

create function pg_temp.count_as(p_user uuid, p_sql text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  execute p_sql into v;
  reset role;
  return v;
end;
$$;

create temp table good as select jsonb_build_object(
  'request_key', 'bb000000-0000-4000-8000-000000000001', 'legal_name', 'Sunrise Laundry Private Limited',
  'display_name', 'Sunrise Laundry', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata',
  'phone_country_code', '+91', 'plan_key', 'growth', 'billing_cycle', 'yearly', 'allowed_branches', 2,
  'paid_until', (current_date + 365)::text, 'owner_name', 'Anitha Menon', 'owner_mobile', '98470 12345',
  'owner_email', 'Anitha@Example.com', 'appointments', true,
  -- Standard 6.1 §2.5 (DL-3342): the first location is made at onboarding.
  'location_address_line1', '12 MG Road', 'location_city', 'Kochi', 'location_state', 'IN-KL',
  'location_postal_code', '682016') v;
grant select on good to authenticated;

-- ===========================================================================
-- 1. Who may onboard (TC-P4M3-01)
-- ===========================================================================

select throws_ok(format($$ select pg_temp.onboard(%L, (select v from good)) $$, :a_owner), '42501', null,
                 'a company Owner cannot onboard a company');
select throws_ok(format($$ select pg_temp.onboard(%L, (select v from good)) $$, :support_user), '42501', null,
                 'Support cannot onboard a company');
reset role;
select ok(not has_function_privilege('authenticated', 'public.platform_onboard_tenant(uuid, inet, jsonb)', 'execute'),
          'signed-in people cannot call the onboarding door at all (server only)');

-- ===========================================================================
-- 2. Checks (TC-P4M3-02)
-- ===========================================================================

select is(pg_temp.onboard(:super_admin, (select v - 'request_key' from good)) ->> 'outcome', 'invalid', 'a request key is needed');
select is(pg_temp.onboard(:super_admin, (select v || '{"legal_name": "X"}' from good)) ->> 'outcome', 'name', 'a real name is needed');
select is(pg_temp.onboard(:super_admin, (select v || '{"time_zone": "Mars/Base"}' from good)) ->> 'outcome', 'region', 'a real time zone is needed');
select is(pg_temp.onboard(:super_admin, (select v || '{"plan_key": "nope"}' from good)) ->> 'outcome', 'plan', 'a real plan is needed');
select is(pg_temp.onboard(:super_admin, (select v || '{"allowed_branches": 0}' from good)) ->> 'outcome', 'branches', 'at least one branch');
select is(pg_temp.onboard(:super_admin, (select v - 'paid_until' from good)) ->> 'outcome', 'paid_until', 'paid until is needed');
select is(pg_temp.onboard(:super_admin, (select v || jsonb_build_object('paid_until', (current_date - 2)::text) from good)) ->> 'outcome',
          'paid_until', 'paid until cannot be in the past');
select is(pg_temp.onboard(:super_admin, (select v || '{"owner_mobile": "12"}' from good)) ->> 'outcome', 'owner_mobile', 'a real mobile is needed');
select is(pg_temp.onboard(:super_admin, (select v || '{"owner_email": "not-an-email"}' from good)) ->> 'outcome', 'owner_email', 'a real email is needed');
select is((select count(*)::int from public.tenants where legal_name = 'Sunrise Laundry Private Limited'), 0, 'nothing was created by a refused form');

-- ===========================================================================
-- 3. The company is created (TC-P4M3-02, TC-P4M3-03)
-- ===========================================================================

create temp table made as select pg_temp.onboard(:super_admin, (select v from good)) r;
select is((select r ->> 'outcome' from made), 'ok', 'the Super admin onboards a company');
create temp table t as select (r ->> 'tenant_id')::uuid id, r ->> 'token' token from made;
select is((select status || '/' || billing_cycle || '/' || allowed_branches || '/' || paid_until || '/' || has_appointments_addon
           from public.tenant_subscriptions where tenant_id = (select id from t)),
          'active/yearly/2/' || (current_date + 365)::text || '/true', 'it is Active with the chosen cycle, branches, paid until and add-on');
select is((select p.plan_key from public.tenant_subscriptions s join public.plans p on p.id = s.plan_id where s.tenant_id = (select id from t)),
          'growth', 'on the chosen plan');
select ok((select organisation_id ~ '^[1-9][0-9]{9}$' and display_name = 'Sunrise Laundry' from public.tenants where id = (select id from t)),
          'with a 10-digit organisation ID and its display name');
select is((select currency_code || '/' || time_zone || '/' || phone_country_code from public.tenant_settings where tenant_id = (select id from t)),
          'INR/Asia/Kolkata/+91', 'and its region settings');
select ok((select count(*) from public.roles where tenant_id = (select id from t) and is_built_in) >= 6
          and (select count(*) from public.payment_modes where tenant_id = (select id from t)) > 0,
          'with the default roles and payment modes');
select is((select sp.full_name || '/' || sp.mobile || '/' || sp.email || '/' || r.base_key || '/' || (sp.user_id is null)
           from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.tenant_id = (select id from t)),
          'Anitha Menon/+919847012345/anitha@example.com/owner/true', 'the Owner is added, with no sign-in yet');
select is(public.auth_check_link((select token from t)) ->> 'purpose', 'owner_setup', 'the set-up link is an Owner set-up link');
select ok((select expires_at between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute'
           from app_auth.one_time_links where tenant_id = (select id from t)), 'valid for 24 hours');
select is((select finished_at is null from public.tenant_setup where tenant_id = (select id from t)), true,
          'the Owner will see the setup wizard');
select is((select count(*)::int from public.platform_activity_log where action = 'platform.tenant.onboarded'), 1, 'it is logged');
select is((pg_temp.onboard(:super_admin, (select v from good)) ->> 'tenant_id')::uuid, (select id from t),
          'a double tap returns the same company');
select is((select count(*)::int from public.tenants where legal_name = 'Sunrise Laundry Private Limited'), 1, 'and creates nothing more');

-- ===========================================================================
-- 4. The setup wizard (TC-P4M3-04)
-- ===========================================================================

insert into public.tenant_setup (tenant_id) values (:tenant_a) on conflict (tenant_id) do update set finished_at = null;
select is(pg_temp.mark(:a_reception, 'branch', 'done'), '42501', 'only the Owner works through the wizard');
select is(pg_temp.mark(:a_owner, 'company', 'skip'), 'cannot_skip', 'steps 1 to 3 cannot be skipped');
-- A step is marked only after its screen was opened (99_m10_setup_steps, DL-6423).
select is(pg_temp.mark(:a_owner, s, 'open'), 'ok', s || ': the screen was opened') from unnest(array['company', 'branch', 'workspaces']) s;
select is(pg_temp.mark(:a_owner, 'branch', 'done') || '/' || pg_temp.mark(:a_owner, 'staff', 'skip'), 'ok/ok',
          'a step is saved as done, another as skipped');
select is(pg_temp.mark(:a_owner, null, 'finish'), 'steps_needed', 'finishing needs steps 1 to 3');
select is(pg_temp.mark(:a_owner, 'company', 'done') || '/' || pg_temp.mark(:a_owner, 'workspaces', 'done') || '/'
          || pg_temp.mark(:a_owner, null, 'finish'), 'ok/ok/ok', 'with them done, the Owner finishes');
select is(pg_temp.count_as(:b_owner, format($$ select count(*) from public.tenant_setup where tenant_id = %L $$, :tenant_a)), 0::bigint,
          'another company never sees this progress');

select * from finish();
rollback;
