-- Phase 4 steps 3, 6, 7 and 8 (P4-M2): module switch layer, plans, overrides, branch limits, upgrade
-- and downgrade, company states, payments, SMS prices and removal. Cards TC-P4M2-01 to TC-P4M2-09.
begin;
\ir _fixtures.psql

select plan(98);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- The Super admin's door, called the way the server calls it (as the Super admin's session).
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb default '{}') returns jsonb
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  return public.platform_tenant_action(pg_temp.sid(), '10.1.1.1', p_action, p_tenant, p_values);
end;
$$;

-- Runs a statement as a signed-in company person; returns 'ok' or the error hint (or code).
create function pg_temp.as_user(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    get stacked diagnostics v = pg_exception_hint;
    if v is null or v = '' then v := sqlstate; end if;
  end;
  reset role;
  return v;
end;
$$;

-- Runs a statement the way a server door does: as the database owner, but with the person's
-- signed-in session in place (so the company-state and module guard applies).
create function pg_temp.as_door(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    get stacked diagnostics v = pg_exception_hint;
    if v is null or v = '' then v := sqlstate; end if;
  end;
  return v;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns jsonb
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as(p_user);
  return public.my_session();
end;
$$;

create function pg_temp.live_user(p_user uuid) returns uuid
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as(p_user);
  return app.session_user_id();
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

-- ===========================================================================
-- 1. Module state (TC-P4M2-01)
-- ===========================================================================

select ok((select bool_and(app.module_on(:tenant_a, k)) from unnest(app.p4_module_keys()) k),
          'a company on the Full plan has every module on');
select ok(app.module_on(:tenant_a, 'appointments'), 'a sandbox company keeps the Appointments add-on');
update public.tenant_subscriptions set plan_id = (select id from public.plans where plan_key = 'core') where tenant_id = :tenant_b;
select ok(not app.module_on(:tenant_b, 'leads') and not app.module_on(:tenant_b, 'loyalty')
          and not app.module_on(:tenant_b, 'recurring_orders') and not app.module_on(:tenant_b, 'insights'),
          'on Core, Leads, Loyalty, recurring orders and Insights are off');
select ok(app.module_on(:tenant_b, 'jobs') and app.module_on(:tenant_b, 'messaging') and app.module_on(:tenant_b, 'access'),
          'on Core, Jobs (Today board and job sheet), Messaging and Access stay on');
select ok(app.module_on(:tenant_a, 'leads'), 'one company''s plan never changes another''s modules');
select ok(app.p4_table_module('free_delivery_entitlements') = 'loyalty' and app.p4_table_module('compensation_settings') = 'loyalty'
          and app.p4_table_module('compensations') = 'loyalty'
          and app.p4_table_module('urgent_surcharges') = 'loyalty',
          'free delivery and late compensation follow the Loyalty switch (review S2-3)');
select ok(not has_function_privilege('service_role', 'app.p4_remove_tenant_data(uuid)', 'execute')
          and not has_function_privilege('service_role', 'app.p4_set_status(uuid, text, text)', 'execute')
          and not has_function_privilege('service_role', 'app.p4_attach_write_guards()', 'execute'),
          'the server key cannot remove a company or change its state directly (review S3-3)');

-- Module off: its records stay readable but cannot be changed (TC-P4M2-02).
select is(pg_temp.as_door(:b_owner, $$ update public.leads set name = 'Changed' where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$),
          'module_off', 'a Core company''s Owner cannot change a lead');
select ok(pg_temp.count_as(:b_owner, $$ select count(*) from public.leads $$) > 0,
          'and still reads the leads (read-only, never deleted)');
select is(pg_temp.as_door(:b_owner, $$ update public.loyalty_settings set earn_percent = earn_percent $$),
          'module_off', 'nor change Loyalty settings');
select is(pg_temp.as_door(:a_owner, $$ update public.leads set name = name where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$),
          'ok', 'the Full company''s Owner still can');
select is(pg_temp.as_user(:b_owner, $$ update public.customers set name = name where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$),
          'ok', 'a Core company still changes its customers');
select ok(jsonb_path_exists(pg_temp.session_of(:b_owner), '$.modules_off[*] ? (@ == "leads")'),
          'the screens learn which modules are off');

-- Overrides.
select is(pg_temp.act('set_override', :tenant_b, '{"module_key": "loyalty", "state": "on", "reason": "Trial"}') ->> 'outcome', 'ok',
          'the Super admin overrides Loyalty on for a Core company');
select ok(app.module_on(:tenant_b, 'loyalty'), 'Loyalty is then on');
select is(pg_temp.as_door(:b_owner, $$ update public.loyalty_settings set earn_percent = earn_percent $$),
          'ok', 'and its settings can be changed');
select is(pg_temp.act('set_override', :tenant_b, '{"module_key": "loyalty", "state": "off"}') ->> 'outcome', 'ok',
          'switching it off again');
select is(pg_temp.as_door(:b_owner, $$ update public.loyalty_settings set earn_percent = earn_percent $$),
          'module_off', 'makes its data read-only again');
select ok(position('app.module_on(b.tenant_id, ''loyalty'')' in pg_get_functiondef('app.run_points_expiry()'::regprocedure)) > 0,
          'the nightly points expiry skips companies with Loyalty off');
select ok(position('app.module_on(s.tenant_id, ''loyalty'')' in pg_get_functiondef('app.run_auto_vip()'::regprocedure)) > 0,
          'and so does the nightly auto VIP');
select is(pg_temp.act('set_override', :tenant_b, '{"module_key": "jobs", "state": "off"}') ->> 'outcome', 'required',
          'a required module can never be overridden off');
select is((select count(*)::int from public.platform_activity_log where action = 'platform.subscription.override'), 2,
          'every override is logged');

-- ===========================================================================
-- 2. Upgrade and downgrade (TC-P4M2-03)
-- ===========================================================================

select is(pg_temp.act('change_plan', :tenant_b, '{"plan_key": "full"}') ->> 'effect', 'now', 'an upgrade takes effect at once');
select ok(app.module_on(:tenant_b, 'leads'), 'so Leads is on at once');
update public.tenant_subscriptions set paid_until = '2026-12-31', billing_cycle = 'monthly' where tenant_id = :tenant_a;
select is(pg_temp.act('change_plan', :tenant_a, '{"plan_key": "core"}'),
          '{"outcome": "ok", "effect": "later", "from": "2027-01-01"}'::jsonb,
          'a downgrade with paid until 31 Dec takes effect on 1 Jan');
select ok(app.module_on(:tenant_a, 'leads'), 'until then the current plan stays');
update public.tenant_subscriptions set pending_plan_from = app.tenant_today(:tenant_a), paid_until = app.tenant_today(:tenant_a) + 10
where tenant_id = :tenant_a;
select ok(app.run_subscription_states() >= 1, 'the hourly run applies a downgrade that is due');
select ok(not app.module_on(:tenant_a, 'leads')
          and (select pending_plan_id is null from public.tenant_subscriptions where tenant_id = :tenant_a),
          'the company is then on Core');
select is(pg_temp.act('change_plan', :tenant_a, '{"plan_key": "full"}') ->> 'effect', 'now', 'back to Full at once');

-- ===========================================================================
-- 3. Branch limit (TC-P4M2-04)
-- ===========================================================================

select is(pg_temp.act('set_branches', :tenant_a, '{"allowed_branches": 1}') ->> 'outcome', 'below_active',
          'allowed branches cannot go below the branches in use');
select is(pg_temp.act('set_branches', :tenant_a, jsonb_build_object('allowed_branches',
            (select count(*) from public.branches where tenant_id = :tenant_a and is_active))) ->> 'outcome', 'ok',
          'the Super admin sets the limit to the branches in use');
select is(pg_temp.as_user(:a_owner, format($$ insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone, created_by)
            values (%L, 'Third', 'Third', 'Road 1', '682001', '9800000000', %L) $$, :tenant_a, :a_owner)),
          'branch_limit', 'one more branch is blocked with "Your plan allows N branches"');
select is(pg_temp.act('set_branches', :tenant_a, '{"allowed_branches": 50}') ->> 'outcome', 'ok', 'raising the limit');
select is(pg_temp.as_user(:a_owner, format($$ insert into public.branches (tenant_id, name, trade_name, address, pin_code, phone, created_by)
            values (%L, 'Third', 'Third', 'Road 1', '682001', '9800000000', %L) $$, :tenant_a, :a_owner)),
          'ok', 'lets the Owner add it');

-- ===========================================================================
-- 4. Company states (TC-P4M2-05, TC-P4M2-06)
-- ===========================================================================

select is(pg_temp.act('set_state', :tenant_a, '{"status": "read_only"}') ->> 'outcome', 'reason_needed', 'a state change needs a reason');
reset role;
insert into public.location_requests (tenant_id, branch_id, token_hash, channel, expires_at)
values (:tenant_a, :a_branch_parent, extensions.digest('p4PausedLinkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'sha256'), 'copy', now() + interval '1 day'),
       (:tenant_b, :b_branch, extensions.digest('p4PausedLinkBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB', 'sha256'), 'copy', now() + interval '1 day');
select is(pg_temp.act('set_state', :tenant_a, '{"status": "read_only", "reason": "Overdue"}') ->> 'outcome', 'ok',
          'the Super admin makes a company read-only');
select is(pg_temp.as_user(:a_owner, format($$ update public.customers set name = name where tenant_id = %L $$, :tenant_a)),
          'company_read_only', 'a read-only company''s Owner cannot change anything');
select is(pg_temp.as_door(:a_reception, format($$ update public.jobs set needs_text = needs_text where tenant_id = %L $$, :tenant_a)),
          'company_read_only', 'nor can its staff');
select is(pg_temp.as_door(:a_reception, format($$ insert into public.jobs (tenant_id) values (%L) $$, :tenant_a)),
          'company_read_only', 'a read-only company cannot create a job (Phase 4 acceptance)');
select ok(pg_temp.count_as(:a_owner, $$ select count(*) from public.customers $$) > 0, 'but they still read everything');
select is(pg_temp.session_of(:a_owner) ->> 'status', 'live',
          'and stay signed in');
select is((select to_status || '/' || reason || '/' || changed_by_kind from public.tenant_status_history
           where tenant_id = :tenant_a order by created_at desc limit 1), 'read_only/Overdue/super_admin',
          'the state history records the change, its reason and who');
select is(pg_temp.as_user(:b_owner, format($$ update public.customers set name = name where tenant_id = %L $$, :tenant_b)),
          'ok', 'the other company is not affected');

select is(pg_temp.act('set_state', :tenant_a, '{"status": "suspended", "reason": "Not paid"}') ->> 'outcome', 'ok', 'suspending');
select ok(pg_temp.live_user(:a_owner) is null,
          'a suspended company''s people have no live session');
select is((select s ->> 'status' || '/' || (s ->> 'ended_reason') from (select pg_temp.session_of(:a_field1) s) x),
          'ended/company_paused', 'their screens sign them out with "company paused"');
select is(public.rating_page('fixture-open-' || :tenant_a) ->> 'state', 'not_found', 'its public rating links stop');
select isnt(public.rating_page('fixture-open-' || :tenant_b) ->> 'state', 'not_found', 'another company''s links still work');
reset role;
select set_config('request.jwt.claims', '', true);
update public.tracking_links set revoked_at = null where token_hash in
  (extensions.digest('fixture-link-LS-000001', 'sha256'), extensions.digest('fixture-link-TD-000001', 'sha256'));
select is((select public.tracking_page('fixture-link-' || j.job_number) ->> 'state' from public.jobs j
           where j.tenant_id = :tenant_a and j.job_number in ('LS-000001', 'TD-000001')), 'not_found',
          'its public tracking links stop too (Phase 4 acceptance)');
select isnt((select public.tracking_page('fixture-link-' || j.job_number) ->> 'state' from public.jobs j
             where j.tenant_id = :tenant_b and j.job_number in ('LS-000001', 'TD-000001')), 'not_found',
          'while another company''s tracking link still answers');
select is(public.locate_page('p4PausedLinkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', '198.51.100.90') ->> 'state', 'not_found',
          'its customer location links answer "not found" too (review S2-2)');
select isnt(public.locate_page('p4PausedLinkBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB', '198.51.100.90') ->> 'state', 'not_found',
          'while another company''s location link still works');
select is(pg_temp.as_door(:a_reception, format($$ update public.jobs set needs_text = needs_text where tenant_id = %L $$, :tenant_a)),
          'company_read_only', 'a door acting for an ended session cannot change a paused company (review S3-1)');
select ok(app.notify(:tenant_a, (select id from public.staff_profiles where tenant_id = :tenant_a limit 1), 'test.event') is null
          and app.notify(:tenant_b, (select id from public.staff_profiles where tenant_id = :tenant_b limit 1), 'test.event') is not null,
          'scheduled alerts make no bells for a suspended company, but still do for others');

select is(pg_temp.act('record_payment', :tenant_a, jsonb_build_object('amount', 1500, 'paid_on', current_date, 'method', 'UPI',
            'period_from', current_date, 'period_to', current_date + 30, 'request_key', 'aa000000-0000-4000-8000-000000000001')) ->> 'outcome',
          'ok', 'recording a payment');
select is((select status || '/' || (paid_until = current_date + 30)::text from public.tenant_subscriptions where tenant_id = :tenant_a),
          'active/true', 'brings the company back to Active and extends paid until');
select is(pg_temp.act('record_payment', :tenant_a, jsonb_build_object('amount', 1500, 'paid_on', current_date, 'method', 'UPI',
            'period_from', current_date, 'period_to', current_date + 30, 'request_key', 'aa000000-0000-4000-8000-000000000001')) ->> 'repeat',
          'true', 'a double tap records it once');
select is(pg_temp.act('reverse_payment', :tenant_a, jsonb_build_object('payment_id',
            (select id from public.subscription_payments where request_key = 'aa000000-0000-4000-8000-000000000001'),
            'reason', 'Wrong company', 'request_key', 'aa000000-0000-4000-8000-000000000002')) ->> 'outcome',
          'ok', 'a payment is corrected by a reversal');
select is(pg_temp.act('reverse_payment', :tenant_a, jsonb_build_object('payment_id',
            (select id from public.subscription_payments where request_key = 'aa000000-0000-4000-8000-000000000001'),
            'reason', 'Again', 'request_key', 'aa000000-0000-4000-8000-000000000003')) ->> 'outcome',
          'already_reversed', 'and only once');

-- Automatic moves.
update public.tenant_subscriptions set paid_until = app.tenant_today(:tenant_a) - 1 where tenant_id = :tenant_a;
select app.run_subscription_states();
select is((select status from public.tenant_subscriptions where tenant_id = :tenant_a), 'read_only',
          'the day after paid until the company becomes read-only by itself');
update public.tenant_subscriptions set paid_until = app.tenant_today(:tenant_a) - 31 where tenant_id = :tenant_a;
select app.run_subscription_states();
select is((select status from public.tenant_subscriptions where tenant_id = :tenant_a), 'suspended',
          '30 days later it is suspended');
update public.tenant_subscriptions set suspended_at = now() - interval '91 days' where tenant_id = :tenant_a;
select app.run_subscription_states();
select is((select status from public.tenant_subscriptions where tenant_id = :tenant_a), 'scheduled_for_removal',
          'after 90 days of suspension it is scheduled for removal, never removed by itself');

-- The Owner's full download before removal (review S2-4, DL-1529).
select is((select s ->> 'status' || '/' || (s ->> 'export_only') from (select pg_temp.session_of(:a_owner) s) x), 'live/true',
          'the Owner of a company scheduled for removal keeps a download-only session');
select is((select s ->> 'status' || '/' || (s ->> 'ended_reason') from (select pg_temp.session_of(:a_manager) s) x),
          'ended/company_paused', 'nobody else of that company does');
select is(pg_temp.as_user(:a_owner, format($$ update public.customers set name = name where tenant_id = %L $$, :tenant_a)),
          'company_read_only', 'the Owner can change nothing');
reset role;
select pg_temp.login_as(:a_owner);
select ok((select 'customers' = any (t) and not ('push_subscriptions' = any (t)) and not ('sms_otps' = any (t))
           from (select public.company_export_tables() t) x),
          'the download lists every company table, without device push keys or sign-in codes');
select is((select jsonb_array_length(public.company_export_page('customers', 0, 2000) -> 'rows')
          )::bigint,
          (select count(*) from public.customers where tenant_id = :tenant_a),
          'the Owner downloads every customer of the company');
select ok((select not exists (select 1 from jsonb_array_elements(public.company_export_page('customers', 0, 2000) -> 'rows') r
                              where (r ->> 'tenant_id')::uuid <> :tenant_a)),
          'and nothing of another company');
select ok((select not exists (select 1 from jsonb_array_elements(public.company_export_page('location_requests', 0, 2000) -> 'rows') r
                              where r ? 'token_hash')
                  and jsonb_array_length(public.company_export_page('location_requests', 0, 2000) -> 'rows') > 0),
          'link code hashes are never in the download');
select is(public.company_export_page('pg_authid', 0, 10) ->> 'outcome',
          'invalid', 'only company tables can be asked for');
select pg_temp.login_as(:b_field);
select throws_ok('select public.company_export_tables()', '42501', null, 'a person who is not the Owner cannot download');
select is(pg_temp.as_user(:a_owner, 'select public.company_export_started()'), 'ok', 'starting a download');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and action = 'company.export.downloaded'), 1,
          'is written to the activity log');
select is(pg_temp.act('set_state', :tenant_a, '{"status": "active", "reason": "Paid in cash"}') ->> 'outcome', 'paid_until_past',
          'Active is refused while paid until is in the past, so the hourly run cannot undo it');
select is(pg_temp.act('set_state', :tenant_a, jsonb_build_object('status', 'active', 'reason', 'Paid in cash',
            'paid_until', app.tenant_today(:tenant_a) - 1)) ->> 'outcome', 'paid_until_past',
          'a new paid until must not be in the past either');
select is(pg_temp.act('set_state', :tenant_a, jsonb_build_object('status', 'active', 'reason', 'Paid in cash',
            'paid_until', app.tenant_today(:tenant_a) + 30)) ->> 'outcome', 'ok',
          'the Super admin brings it back with a new paid until');
select app.run_subscription_states();
select app.run_subscription_states();
select is((select status || '/' || (paid_until = app.tenant_today(:tenant_a) + 30)::text
             from public.tenant_subscriptions where tenant_id = :tenant_a), 'active/true',
          'and two hourly runs later it is still Active');

-- One company's failure does not stop the hourly run for the others (review S3-6).
reset role;
create temp table sub_before as select tenant_id, paid_until, status from public.tenant_subscriptions where tenant_id in (:tenant_a, :tenant_b);
update public.tenant_subscriptions set paid_until = app.tenant_today(tenant_id) - 1 where tenant_id in (:tenant_a, :tenant_b);
create function public.p4_test_fail() returns trigger language plpgsql as $f$
begin
  if new.tenant_id = 'e2000000-0000-4000-8000-000000000000' then raise exception 'test failure'; end if;
  return new;
end $f$;
create trigger p4_test_fail before update on public.tenant_subscriptions for each row execute function public.p4_test_fail();
select app.run_subscription_states();
select is((select string_agg(status, '/' order by tenant_id) from public.tenant_subscriptions where tenant_id in (:tenant_a, :tenant_b)),
          'read_only/active', 'one company''s failure leaves it as it was while the others still move');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_b and action = 'subscription.states.failed'), 1,
          'and the failure is written to that company''s activity log');
drop trigger p4_test_fail on public.tenant_subscriptions;
drop function public.p4_test_fail();
update public.tenant_subscriptions s set paid_until = b.paid_until, status = b.status from sub_before b where b.tenant_id = s.tenant_id;

-- ===========================================================================
-- 5. SMS prices and plans (TC-P4M2-07)
-- ===========================================================================

select is(pg_temp.act('set_sms_price', :tenant_a, '{"price": 0.25, "request_key": "aa000000-0000-4000-8000-000000000010"}') ->> 'outcome',
          'ok', 'the Super admin sets a company''s SMS price');
select is((select price_per_credit from public.sms_price where tenant_id = :tenant_a order by created_at desc limit 1), 0.2500::numeric,
          'it is stored');
select is(pg_temp.act('set_sms_default', null, '{"price": 0.2}') ->> 'outcome', 'ok', 'and the platform default');
select is(pg_temp.act('set_plan', null, '{"plan_key": "growth", "monthly_price": 999, "branches_included": 2, "modules": {"insights": false}}') ->> 'outcome',
          'ok', 'the Super admin sets a plan''s price, branches and modules');
select is((select monthly_price::int::text || '/' || branches_included from public.plans where plan_key = 'growth'), '999/2', 'they are stored');
select is(pg_temp.act('set_plan', null, '{"plan_key": "growth", "modules": {"jobs": false}}') ->> 'outcome', 'invalid',
          'a required module can never be off in a plan');

-- ===========================================================================
-- 6. Who may use the door (TC-P4M2-08)
-- ===========================================================================

select throws_ok(format($$ select public.platform_tenant_action(%L, '10.1.1.1', 'set_state', %L, '{"status": "active", "reason": "x y z"}') $$,
                        (select pg_temp.sid() from (select pg_temp.login_as(:a_owner)) x), :tenant_a),
                 '42501', null, 'a company Owner is refused by the platform door');
select throws_ok(format($$ select public.platform_tenant_action(%L, '10.1.1.1', 'set_state', %L, '{"status": "active", "reason": "x y z"}') $$,
                        (select pg_temp.sid() from (select pg_temp.login_as(:support_user)) x), :tenant_a),
                 '42501', null, 'Support is refused by the platform door');

-- ===========================================================================
-- 7. Removal (TC-P4M2-09)
-- ===========================================================================

select is(pg_temp.act('remove', :tenant_b, '{"confirm_name": "x", "reason": "Closed"}') ->> 'outcome', 'not_scheduled',
          'only a company scheduled for removal can be removed');
select pg_temp.act('set_state', :tenant_b, '{"status": "suspended", "reason": "Not paid"}');
select is(pg_temp.act('set_state', :tenant_b, '{"status": "scheduled_for_removal", "reason": "Closed"}') ->> 'outcome', 'ok',
          'a suspended company is scheduled for removal');
select is(pg_temp.act('remove', :tenant_b, jsonb_build_object('confirm_name', (select display_name from public.tenants where id = :tenant_b),
            'reason', 'Closed')) ->> 'outcome', 'too_early', 'removal waits 7 days');
update public.tenant_subscriptions set removal_scheduled_at = now() - interval '8 days' where tenant_id = :tenant_b;
select is(pg_temp.act('remove', :tenant_b, '{"confirm_name": "Some other name", "reason": "Closed"}') ->> 'outcome', 'name_mismatch',
          'removal needs the company name typed');
create temp table b_users as select user_id from public.staff_profiles where tenant_id = :tenant_b and user_id is not null;
insert into storage.objects (bucket_id, name) values ('attachments', :tenant_b || '/customers/x/photo.jpg');
select is(pg_temp.act('remove', :tenant_b, jsonb_build_object('confirm_name', upper((select display_name from public.tenants where id = :tenant_b)),
            'reason', 'Closed')) ->> 'outcome', 'ok', 'with the name typed, the company is removed');
create function pg_temp.rows_left(p_tenant uuid) returns text
language plpgsql as $$
declare r record; v bigint; v_out text := '';
begin
  for r in select c.table_name from information_schema.columns c join information_schema.tables t
           on t.table_schema = c.table_schema and t.table_name = c.table_name and t.table_type = 'BASE TABLE'
           where c.table_schema = 'public' and c.column_name = 'tenant_id'
             and c.table_name not in ('tenants', 'tenant_subscriptions', 'subscription_payments', 'subscription_terms', 'tenant_status_history',
                                      'tenant_module_overrides', 'sms_price') loop
    -- The activity entry that records the removal itself (a change to the kept subscription) stays.
    execute format('select count(*) from public.%I where tenant_id = $1', r.table_name)
      || case when r.table_name = 'activity_log' then ' and record_type <> ''tenant_subscriptions''' else '' end
      into v using p_tenant;
    if v > 0 then v_out := v_out || r.table_name || ' '; end if;
  end loop;
  return v_out;
end;
$$;
select is(pg_temp.rows_left(:tenant_b), '', 'no rows of the removed company are left in any company table');
select ok((select count(*) from app_auth.sessions where tenant_id = :tenant_b) = 0
          and (select count(*) from auth.users where id in (select user_id from b_users)) = 0,
          'nor any of its sign-ins');
select is((select count(*)::int from app.p4_storage_removals where tenant_id = :tenant_b), 1, 'its stored files are queued for deletion');
select is((select status || '/' || removal_reason from public.tenant_subscriptions where tenant_id = :tenant_b), 'removed/Closed',
          'the company row is kept with its state, dates and reason');
select ok(pg_temp.rows_left(:tenant_a) <> '' and (select count(*) from public.customers where tenant_id = :tenant_a) > 0,
          'the other company keeps all its rows');
select throws_ok(format($$ delete from public.activity_log where tenant_id = %L $$, :tenant_a), null, null,
                 'after a removal the append-only rules are back on for everyone');

select * from finish();
rollback;
