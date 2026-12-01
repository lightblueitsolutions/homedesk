-- Phase 4 steps 1 and 2 (P4-M1): schema rules, Super admin and Support, the platform console reads
-- and the platform user door. Cards TC-P4M1-01 to TC-P4M1-08.
begin;
\ir _fixtures.psql

select plan(100);

-- Session id of the current test sign-in.
create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- Counts rows of a table as the current role (null when reading is refused).
create function pg_temp.visible(p_table text, p_tenant uuid) returns bigint
language plpgsql as $$
declare v bigint;
begin
  execute format('select count(*) from public.%I where tenant_id = $1', p_table) into v using p_tenant;
  return v;
exception when insufficient_privilege then
  return null;
end;
$$;

-- Tries a write as the current role. 'none' when nothing changed or the write was refused.
create function pg_temp.try_write(p_sql text) returns text
language plpgsql as $$
declare v bigint;
begin
  execute p_sql;
  get diagnostics v = row_count;
  return case when v = 0 then 'none' else v || ' rows' end;
exception when others then
  return 'none';
end;
$$;

create temp table tenant_tables as
  select c.table_name::text from information_schema.columns c
  join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
  where c.table_schema = 'public' and c.column_name = 'tenant_id' and t.table_type = 'BASE TABLE';
grant select on tenant_tables to authenticated;

-- ===========================================================================
-- 1. Plans and module sets (TC-P4M1-01)
-- ===========================================================================

select results_eq($$ select plan_key from public.plans order by sort_order $$,
                  array['core', 'growth', 'full'], 'three plans: Core, Growth, Full');
select is((select count(*)::int from public.plans
           where monthly_price is not null or yearly_price is not null or branches_included is not null
              or extra_branch_monthly_price is not null or extra_branch_yearly_price is not null),
          0, 'no plan price or branch count is invented: all wait for Ibrahim');
select results_eq($$ select pm.module_key from public.plan_modules pm join public.plans p on p.id = pm.plan_id
                     where p.plan_key = 'core' and not pm.is_on order by pm.module_key $$,
                  array['insights', 'leads', 'loyalty', 'recurring_orders'],
                  'Core leaves out recurring orders, loyalty, leads and full insights');
select is((select count(*)::int from public.plan_modules pm join public.plans p on p.id = pm.plan_id
           where p.plan_key in ('growth', 'full') and not pm.is_on), 0, 'Growth and Full have every module');
select throws_ok($$ update public.plan_modules set is_on = false
                    where module_key = 'jobs' and plan_id = (select id from public.plans where plan_key = 'full') $$,
                 '23514', null, 'a required module can never be off in a plan');
select throws_ok($$ update public.plans set plan_key = 'gold' where plan_key = 'full' $$, '42501', null,
                 'a plan key never changes');
select throws_ok($$ delete from public.plans where plan_key = 'core' $$, '42501', null, 'a plan is never deleted');

-- ===========================================================================
-- 2. Subscriptions, overrides, state history (TC-P4M1-02)
-- ===========================================================================

select is((select count(*)::int from public.tenant_subscriptions where tenant_id in (:tenant_a, :tenant_b)), 2,
          'each tenant has one subscription row from the start');
select is((select p.plan_key from public.tenant_subscriptions s join public.plans p on p.id = s.plan_id
           where s.tenant_id = :tenant_a), 'full', 'a tenant made outside onboarding starts on Full (DL-1507)');
select is((select count(*)::int from public.tenant_module_overrides where tenant_id = :tenant_a and override_state = 'from_plan'),
          12, 'every module follows the plan until the super admin overrides it');
select throws_ok($$ update public.tenant_module_overrides set override_state = 'off'
                    where tenant_id = 'd1000000-0000-4000-8000-000000000000' and module_key = 'money' $$,
                 '23514', null, 'a required module cannot be overridden off');
select lives_ok($$ update public.tenant_module_overrides set override_state = 'on'
                   where tenant_id = 'd1000000-0000-4000-8000-000000000000' and module_key = 'loyalty' $$,
                'an optional module can be overridden on');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a
           and action = 'platform.module_override.updated'), 1, 'the override change is in the activity log');
select throws_ok($$ delete from public.tenant_module_overrides where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$,
                 '42501', null, 'overrides are never deleted');
select throws_ok($$ delete from public.tenant_subscriptions where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$,
                 '42501', null, 'subscriptions are never deleted');
select throws_ok($$ insert into public.tenant_subscriptions (tenant_id, plan_id)
                    select 'd1000000-0000-4000-8000-000000000000', id from public.plans where plan_key = 'core' $$,
                 '23505', null, 'one subscription per tenant');

select is((select count(*)::int from public.tenant_status_history where tenant_id = :tenant_b and to_status = 'active'
           and from_status is null), 1, 'the first state is recorded with the subscription');
select set_config('app.p4_status_reason', 'Payment overdue (test)', true);
update public.tenant_subscriptions set status = 'read_only' where tenant_id = :tenant_b;
select results_eq($$ select from_status, to_status, reason, changed_by_kind from public.tenant_status_history
                     where tenant_id = 'e2000000-0000-4000-8000-000000000000' order by created_at desc, from_status nulls last limit 1 $$,
                  $$ values ('active'::text, 'read_only'::text, 'Payment overdue (test)'::text, 'system'::text) $$,
                  'a state change writes its history row in the same step, with the reason');
select ok((select status_changed_at = now() from public.tenant_subscriptions where tenant_id = :tenant_b),
          'the state change time is stamped');
update public.tenant_subscriptions set status = 'removed' where tenant_id = :tenant_b;
select throws_ok($$ update public.tenant_subscriptions set status = 'active' where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$,
                 '42501', null, 'removed is final');
select throws_ok($$ update public.tenant_status_history set reason = 'changed' $$, '42501', null,
                 'state history can never be changed');
select throws_ok($$ update public.tenant_subscriptions set pending_plan_id = (select id from public.plans where plan_key = 'core')
                    where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$,
                 '23514', null, 'a pending downgrade always has its start date');

-- ===========================================================================
-- 3. Subscription payments: append-only, reversals only (TC-P4M1-03)
-- ===========================================================================

select throws_ok($$ update public.subscription_payments set amount = 1 $$, '42501', null, 'a payment can never be edited');
select throws_ok($$ delete from public.subscription_payments $$, '42501', null, 'a payment can never be deleted');
select throws_ok($$ insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, period_from,
                    period_to, note, reverses_payment_id, recorded_by_user_id, request_key)
                    values ('d1000000-0000-4000-8000-000000000000', 'reversal', current_date, 1000.00, 'Bank', current_date,
                    current_date, 'wrong', 'd1f40000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000001',
                    gen_random_uuid()) $$,
                 '23505', null, 'a payment is reversed at most once');
insert into public.subscription_payments (id, tenant_id, entry_kind, paid_on, amount, method, period_from, period_to,
                                          recorded_by_user_id, request_key)
values ('d1f40000-0000-4000-8000-000000000009', :tenant_a, 'payment', current_date, 700, 'Cash', current_date,
        current_date + 30, :super_admin, gen_random_uuid());
select throws_ok($$ insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, period_from,
                    period_to, note, reverses_payment_id, recorded_by_user_id, request_key)
                    values ('d1000000-0000-4000-8000-000000000000', 'reversal', current_date, 100, 'Cash', current_date,
                    current_date, 'part', 'd1f40000-0000-4000-8000-000000000009', '5a000000-0000-4000-8000-000000000001',
                    gen_random_uuid()) $$,
                 '23514', null, 'a reversal is for the full amount');
select throws_ok($$ insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, period_from,
                    period_to, note, reverses_payment_id, recorded_by_user_id, request_key)
                    select tenant_id, 'reversal', current_date, amount, 'Bank', current_date, current_date, 'again', id,
                    '5a000000-0000-4000-8000-000000000001', gen_random_uuid()
                    from public.subscription_payments where tenant_id = 'd1000000-0000-4000-8000-000000000000'
                    and entry_kind = 'reversal' limit 1 $$,
                 '23514', null, 'a reversal is never reversed');
select throws_ok($$ insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method, period_from,
                    period_to, note, reverses_payment_id, recorded_by_user_id, request_key)
                    values ('d1000000-0000-4000-8000-000000000000', 'reversal', current_date, 500, 'UPI', current_date,
                    current_date, 'cross', 'e2f40000-0000-4000-8000-000000000001', '5a000000-0000-4000-8000-000000000001',
                    gen_random_uuid()) $$,
                 '23514', null, 'a reversal cannot point at another tenant''s payment');
select is((select sum(signed_amount) from public.subscription_payments where tenant_id = :tenant_a), 700.00::numeric,
          'a reversed payment counts as zero; the open one counts in full');
select throws_ok($$ update public.sms_price set price_per_credit = 0 $$, '42501', null, 'SMS prices are never edited');
select throws_ok($$ insert into public.sms_price_defaults (price_per_credit, set_by_user_id)
                    values (0.2, '5a000000-0000-4000-8000-000000000001');
                    update public.sms_price_defaults set price_per_credit = 0 $$, '42501', null,
                 'the platform SMS price is never edited');

-- ===========================================================================
-- 4. Who is who: Super admin, Support, tenant users (TC-P4M1-05)
-- ===========================================================================

select pg_temp.login_as(:super_admin);
set local role authenticated;
select ok(app.is_super_admin() and not app.is_platform_support() and app.is_platform_user(), 'the super admin is a super admin');
select is(public.my_access() ->> 'platform_role', 'super_admin', 'the screens learn the super admin role');
reset role;

select pg_temp.login_as(:support_user);
set local role authenticated;
select ok(not app.is_super_admin(), 'Support is not a super admin');
select ok(app.is_platform_support() and app.is_platform_user(), 'Support is a platform user with the Support role');
select is(public.my_access() ->> 'platform_role', 'support', 'the screens learn the Support role');
select is(public.my_access() ->> 'kind', 'platform', 'Support gets the platform screens');
reset role;

select pg_temp.login_as(:a_owner);
set local role authenticated;
select ok(not app.is_platform_user() and not app.is_platform_support() and not app.is_super_admin(),
          'an Owner is no platform user');
reset role;

-- ===========================================================================
-- 5. Support sees exactly what the super admin sees, in every tenant table (TC-P4M1-06)
-- ===========================================================================

create temp table sa_counts as select table_name, 0::bigint as a_rows, 0::bigint as b_rows from tenant_tables;
create temp table support_counts (like sa_counts);
grant all on sa_counts, support_counts to authenticated;

select pg_temp.login_as(:super_admin);
set local role authenticated;
update sa_counts set a_rows = coalesce(pg_temp.visible(table_name, 'd1000000-0000-4000-8000-000000000000'), -1),
                     b_rows = coalesce(pg_temp.visible(table_name, 'e2000000-0000-4000-8000-000000000000'), -1);
reset role;
select pg_temp.login_as(:support_user);
set local role authenticated;
insert into support_counts
select table_name, coalesce(pg_temp.visible(table_name, 'd1000000-0000-4000-8000-000000000000'), -1),
       coalesce(pg_temp.visible(table_name, 'e2000000-0000-4000-8000-000000000000'), -1)
from tenant_tables;
reset role;

select is_empty($$ select s.table_name, s.a_rows, s.b_rows, x.a_rows, x.b_rows
                   from sa_counts s join support_counts x using (table_name)
                   where (s.a_rows, s.b_rows) is distinct from (x.a_rows, x.b_rows) $$,
                'Support reads the same rows as the super admin in every tenant table (both tenants)');
select ok((select count(*) from support_counts where a_rows > 0 and b_rows > 0) >= 100,
          'and that is real data: Support sees rows of both tenants in 100+ tables');

-- Support can never write: every tenant table refuses an update, a delete and an insert.
create temp table support_writes (table_name text, check_name text, outcome text);
grant all on support_writes to authenticated;
create function pg_temp.support_write_checks() returns void
language plpgsql as $$
declare
  t text;
  v_cols text;
begin
  for t in select table_name from tenant_tables order by table_name loop
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into v_cols
    from pg_attribute a where a.attrelid = ('public.' || quote_ident(t))::regclass and a.attnum > 0
      and not a.attisdropped and a.attgenerated = '' and a.attidentity = '' and a.attname <> 'id';
    perform pg_temp.login_as('5a000000-0000-4000-8000-000000000002');
    perform set_config('role', 'authenticated', true);
    insert into support_writes values
      (t, 'update', pg_temp.try_write(format('update public.%I set tenant_id = tenant_id', t))),
      (t, 'delete', pg_temp.try_write(format('delete from public.%I', t))),
      (t, 'insert', pg_temp.try_write(format('insert into public.%I (%s) select %s from public.%I limit 1', t, v_cols, v_cols, t)));
    perform set_config('role', 'none', true);
  end loop;
end;
$$;
select pg_temp.support_write_checks();
select is_empty($$ select * from support_writes where outcome <> 'none' $$,
                'Support cannot insert, change or delete a row in any tenant table');
select is((select count(*)::int from support_writes), (select count(*)::int * 3 from tenant_tables),
          'every tenant table was tried three ways');

select pg_temp.login_as(:support_user);
set local role authenticated;
select is(pg_temp.try_write($$ update public.tenants set display_name = 'Changed by support' $$), 'none',
          'Support cannot rename a tenant');
select is(pg_temp.try_write($$ update public.tenant_settings set idle_sign_out_minutes = 60 $$), 'none',
          'Support cannot change tenant settings');
select is(pg_temp.try_write($$ update public.platform_admins set platform_role = 'super_admin' $$), 'none',
          'Support cannot make itself a super admin');
select is((select count(*)::int from storage.objects), 0, 'Support cannot see any stored file (no downloads)');
select is((select count(*)::int from public.platform_admins), 1, 'Support sees only its own platform user row');
select is((select count(*)::int from public.platform_activity_log), 0, 'Support cannot read the platform log');
select is((select count(*)::int from public.platform_users_list()), 0, 'Support gets no platform users list');
select is((select count(*)::int from public.platform_tenant_list()), 2, 'Support sees the tenant list');
select is((select count(*)::int from public.platform_tenant_modules(:tenant_a)), 12, 'Support sees a tenant''s modules');
select is((select count(*)::int from public.access_sign_in_overview(:tenant_a)) > 0, true,
          'Support sees a tenant''s sign-in overview');
reset role;

-- The write doors refuse Support, even with a live session.
select pg_temp.login_as(:support_user);
select throws_ok(format($$ select public.platform_save_tenant_settings(%L, '10.1.1.1', %L, '{}'::jsonb) $$, pg_temp.sid(), :tenant_a),
                 '42501', null, 'Support cannot save tenant settings through the door');
select pg_temp.login_as(:support_user);
select throws_ok(format($$ select public.platform_sms_action(%L, '10.1.1.1', 'top_up', jsonb_build_object('tenant_id', %L,
                    'credits', 10, 'note', 'support try', 'request_key', gen_random_uuid())) $$, pg_temp.sid(), :tenant_a),
                 '42501', null, 'Support cannot add SMS credits');
select pg_temp.login_as(:support_user);
select throws_ok(format($$ select public.platform_user_action(%L, '10.1.1.1', 'deactivate', %L) $$, pg_temp.sid(), :super_admin),
                 '42501', null, 'Support cannot manage platform users');
select pg_temp.login_as(:support_user);
select throws_ok(format($$ select public.access_action(%L, '10.1.1.1', 'disable', %L, 'support try') $$, pg_temp.sid(), :a_field1),
                 '42501', null, 'Support cannot act on a tenant''s staff sign-in');

-- ===========================================================================
-- 6. Tenant users (Owners included) never reach a platform function (TC-P4M1-07)
-- ===========================================================================

select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*)::int from public.platform_tenant_list()), 0, 'an Owner gets no tenant list');
select is((select count(*)::int from public.platform_tenant_modules(:tenant_a)), 0, 'an Owner gets no module list, even their own');
select is((select count(*)::int from public.platform_users_list()), 0, 'an Owner gets no platform users');
select is((select count(*)::int from public.plans), 0, 'an Owner cannot read the plan list');
select is((select count(*)::int from public.sms_price_defaults), 0, 'an Owner cannot read the platform SMS price');
select is((select count(*)::int from public.tenant_subscriptions), 1, 'an Owner reads only their own subscription');
select is(pg_temp.try_write($$ update public.tenant_subscriptions set paid_until = current_date + 365 $$), 'none',
          'an Owner cannot extend their own paid-until date');
select is(pg_temp.try_write($$ update public.tenant_module_overrides set override_state = 'on' $$), 'none',
          'an Owner cannot switch on a module');
select is(pg_temp.try_write($$ insert into public.subscription_payments (tenant_id, entry_kind, paid_on, amount, method,
          period_from, period_to, recorded_by_user_id, request_key) values ('d1000000-0000-4000-8000-000000000000', 'payment',
          current_date, 1, 'x', current_date, current_date, '5a000000-0000-4000-8000-000000000001', gen_random_uuid()) $$),
          'none', 'an Owner cannot record a payment');
select throws_ok(format($$ select public.platform_user_action(%L, '10.1.1.1', 'reactivate', %L) $$, pg_temp.sid(), :a_owner),
                 '42501', null, 'an Owner cannot call the platform user door');
select throws_ok($$ select public.auth_check_platform_link('x') $$, '42501', null,
                 'an Owner cannot probe platform set-up links');
reset role;
-- Even with the server key path, an Owner's session is refused by the door itself.
select pg_temp.login_as(:a_owner);
select throws_ok(format($$ select public.platform_user_action(%L, '10.1.1.1', 'reactivate', %L) $$, pg_temp.sid(), :super_admin),
                 '42501', null, 'the platform user door refuses an Owner''s session');

-- ===========================================================================
-- 7. Platform users and set-up links (TC-P4M1-08)
-- ===========================================================================

insert into auth.users (id, email) values
  ('5a000000-0000-4000-8000-0000000000a1', 'p.' || repeat('a', 32) || '@login.homedesk.invalid'),
  ('5a000000-0000-4000-8000-0000000000a2', 'not-hidden@example.com');
create temp table tok (token text);
grant all on tok to authenticated;

select pg_temp.login_as(:super_admin);
insert into tok select public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'add', '5a000000-0000-4000-8000-0000000000a1',
  '{"full_name": "New Support", "username": "new.support", "email": "Support@Example.com", "role": "support"}') ->> 'token';
select ok((select token ~ '^[A-Za-z0-9_-]{40,60}$' from tok), 'adding a platform user gives a set-up link');
select results_eq($$ select platform_role, is_active from public.platform_admins where user_id = '5a000000-0000-4000-8000-0000000000a1' $$,
                  $$ values ('support'::text, true) $$, 'the new user is an active Support user');
select is((select email from app_auth.platform_logins where user_id = '5a000000-0000-4000-8000-0000000000a1'),
          'support@example.com', 'the sign-in code email is kept, in lower case');
select is((select count(*)::int from app_auth.platform_links where token_hash = (select app.auth_hash_token(token) from tok)), 1,
          'only the hash of the link is stored');
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'add', '5a000000-0000-4000-8000-0000000000a2',
  '{"full_name": "Other", "username": "other.user", "email": "o@example.com", "role": "support"}') ->> 'outcome', 'invalid',
          'a sign-in without a HomeDesk hidden address is refused');
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'add', '5a000000-0000-4000-8000-0000000000a1',
  '{"full_name": "Again", "username": "again.user", "email": "o@example.com", "role": "support"}') ->> 'outcome', 'invalid',
          'an existing platform user cannot be added twice');
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'add', gen_random_uuid(),
  format('{"full_name": "Dup", "username": "%s", "email": "o@example.com", "role": "support"}',
         (select username from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000001'))::jsonb) ->> 'outcome',
          'username_taken', 'a username already used by a staff member is refused');

-- The link: looks fine, works once, sets a password that signs in.
select is((public.auth_check_platform_link((select token from tok)) ->> 'username'), 'new.support', 'the link shows the username');
select is((public.auth_redeem_platform_link((select token from tok), 'short', '10.1.1.1') ->> 'outcome'), 'too_short',
          'the password rules apply');
select is((public.auth_redeem_platform_link((select token from tok), 'Support2026', '10.1.1.1') ->> 'outcome'), 'ok',
          'the link sets the password');
select is((public.auth_redeem_platform_link((select token from tok), 'Support2027', '10.1.1.1') ->> 'outcome'), 'invalid',
          'the link works only once');
select is((public.auth_password_sign_in('platform', 'new.support', 'Support2026', '10.1.1.2') ->> 'outcome'), 'ok',
          'the new Support user signs in with password (then the email code)');

-- An expired link is refused.
select pg_temp.login_as(:super_admin);
truncate tok;
insert into tok select public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'new_link', '5a000000-0000-4000-8000-0000000000a1') ->> 'token';
update app_auth.platform_links set expires_at = now() - interval '1 second'
where token_hash = (select app.auth_hash_token(token) from tok);
select is((public.auth_check_platform_link((select token from tok)) ->> 'valid'), 'false', 'a link older than 24 hours is refused');

-- Role, switch off, and the last super admin.
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'deactivate', :super_admin) ->> 'outcome', 'self',
          'a super admin cannot switch themself off');
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'set_role', :super_admin, '{"role": "support"}') ->> 'outcome',
          'self', 'a super admin cannot demote themself');
select pg_temp.login_as('5a000000-0000-4000-8000-0000000000a1');
create temp table support_session as select pg_temp.sid() as sid;
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'deactivate', '5a000000-0000-4000-8000-0000000000a1') ->> 'outcome',
          'ok', 'the super admin switches a Support user off');
select is((select revoked_reason from app_auth.sessions where session_id = (select sid from support_session)), 'disabled',
          'switching off ends their sessions at once');
select is((public.auth_password_sign_in('platform', 'new.support', 'Support2026', '10.1.1.2') ->> 'outcome'), 'refused',
          'a switched-off platform user cannot sign in');
select pg_temp.login_as(:super_admin);
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'set_role', '5a000000-0000-4000-8000-0000000000a1',
  '{"role": "super_admin"}') ->> 'outcome', 'ok', 'a role can be changed');
select is((select count(*)::int from public.platform_activity_log where record_id = '5a000000-0000-4000-8000-0000000000a1'), 5,
          'add, link, switch off, role change and link use are in the platform log');
select is((select count(*)::int from public.platform_activity_log where record_id = '5a000000-0000-4000-8000-0000000000a1'
           and ip_address = '10.1.1.1'), 5, 'each with the visitor address');

-- A super admin switched off by another loses the doors at once (live check, not the sign-in).
insert into auth.users (id, email) values ('5a000000-0000-4000-8000-0000000000a3', 'p.' || repeat('b', 32) || '@login.homedesk.invalid');
insert into public.platform_admins (user_id, full_name, platform_role) values ('5a000000-0000-4000-8000-0000000000a3', 'Second SA', 'super_admin');
select pg_temp.login_as(:super_admin);
create temp table first_sa as select pg_temp.sid() as sid;
select pg_temp.login_as('5a000000-0000-4000-8000-0000000000a3');
select is(public.platform_user_action(pg_temp.sid(), '10.1.1.1', 'deactivate', :super_admin) ->> 'outcome', 'ok',
          'with two super admins, one may switch the other off');
select throws_ok(format($$ select public.platform_user_action(%L, '10.1.1.1', 'reactivate', %L) $$,
                        (select sid from first_sa), '5a000000-0000-4000-8000-0000000000a1'),
                 '42501', null, 'the switched-off super admin is refused at once');

-- Support twins (DL-1508, review B1): each twin is "is Support AND (source rule)", one per source
-- rule, none left over, and a later tightening of a company rule is not undone by a stale twin.
reset role;
create temp view twins as
  select p.tablename, p.policyname, p.qual
  from pg_policies p
  join pg_catalog.pg_policy pol on pol.polname = p.policyname
  join pg_catalog.pg_class c on c.oid = pol.polrelid and c.relname = p.tablename
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
  join pg_catalog.pg_description d
    on d.objoid = pol.oid and d.classoid = 'pg_catalog.pg_policy'::regclass and d.objsubid = 0
  where p.schemaname = 'public' and d.description = 'p4 support twin';
create temp view twin_sources as
  select p.tablename, p.policyname, left(p.policyname, 50) || '_support' as twin_name
  from pg_policies p
  where p.schemaname = 'public' and p.cmd in ('SELECT', 'ALL') and p.permissive = 'PERMISSIVE'
    and p.qual like '%app.is_super_admin()%'
    and p.tablename not in ('platform_admins', 'platform_activity_log', 'sms_templates');

select is_empty($$ select policyname from twins
                   where qual not like '(( SELECT app.is_platform_support() AS is_platform_support) AND %' $$,
                'every Support twin starts with "is Support AND", so it never lets a company user in');
select is_empty($$ select s.policyname from twin_sources s
                   left join twins t on t.tablename = s.tablename and t.policyname = s.twin_name
                   where t.policyname is null $$,
                'every Super admin read rule has its Support twin');
select is_empty($$ select t.policyname from twins t
                   left join twin_sources s on s.tablename = t.tablename and s.twin_name = t.policyname
                   where s.policyname is null $$,
                'no Support twin is left without its source rule');
select is_empty($$ select policyname from pg_policies where schemaname = 'public'
                   and tablename in ('platform_admins', 'platform_activity_log', 'sms_templates')
                   and qual like '%is_platform_support%' $$,
                'platform users, the platform log and SMS texts get no Support twin');
select is_empty($$ select p.policyname from pg_policies p where p.schemaname = 'public'
                   and p.qual like '%is_platform_support%' and p.cmd <> 'SELECT'
                   and p.policyname not in (select policyname from twins) $$,
                'Support appears in no rule other than its read-only twins');

-- Probe: a later migration tightens customers_select to Super admin only and re-runs the mirror.
create temp table before_twins as select count(*) as n from twins;
drop policy customers_select on public.customers;
create policy customers_select on public.customers for select to authenticated
  using ((select app.is_super_admin()));
select is(app.p4_mirror_support_reads(), (select n::int from before_twins),
          'running the mirror again rebuilds the same number of twins');
select pg_temp.login_as(:a_field2);
set local role authenticated;
select is(pg_temp.visible('customers', :tenant_a), 0::bigint,
          'after the rule is tightened, field staff no longer read customers through any twin');
reset role;
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is(pg_temp.visible('customers', :tenant_a), 0::bigint,
          'after the rule is tightened, the Owner no longer reads customers through any twin');
reset role;
select pg_temp.login_as(:support_user);
set local role authenticated;
select ok(pg_temp.visible('customers', :tenant_a) > 0, 'Support still reads customers, as the Super admin does');
reset role;

select * from finish();
rollback;
