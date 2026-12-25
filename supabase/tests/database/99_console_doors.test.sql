-- Product Admin Console: what it reads and every action it runs (standard 8.1 §24.6, §24.8, §1.7).
-- Every old /platform function works through the one action door, with a fresh second step and a log
-- entry. Cards TC-P24M12-05, -09, -10.
begin;
\ir _fixtures.psql
select plan(118);

create function pg_temp.h(p text) returns text language sql as $$ select encode(extensions.digest(p, 'sha256'), 'hex') $$;
create function pg_temp.r(p_what text, p_args jsonb default '{}', p_token text default 'tok') returns jsonb language sql as $$
  select public.console_read(pg_temp.h(p_token), '10.0.0.1', 'Chrome on Windows', p_what, p_args) $$;
create function pg_temp.d(p_action text, p_values jsonb default '{}', p_org text default null, p_token text default 'tok') returns text language sql as $$
  select public.console_action(pg_temp.h(p_token), '10.0.0.1', 'Chrome on Windows', p_action, p_org, p_values) ->> 'outcome' $$;
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;

select app.console_add_product_admin('First Admin', 'admin.one@test.invalid'), app.console_add_product_admin('Second Admin', 'admin.two@test.invalid');
create temp table adm as select user_id, email from app_auth.console_accounts;
update app_auth.console_accounts set password_hash = 'x', totp_secret_enc = repeat('x', 30), set_up_at = now();
create function pg_temp.open_session(p_token text, p_email text) returns void language plpgsql as $$
declare v_u uuid := (select user_id from adm where email = p_email); v_s uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at) values (v_s, v_u, 'platform', true, now());
  insert into app_auth.console_sessions (user_id, token_hash, step, opened_at, second_step_at, session_id) values (v_u, pg_temp.h(p_token), 'open', now(), now(), v_s);
end $$;
select pg_temp.open_session('tok', 'admin.one@test.invalid');
select organisation_id as org_a from public.tenants where id = :tenant_a \gset
select organisation_id as org_b from public.tenants where id = :tenant_b \gset
update public.subscription_terms set status = 'cancelled' where tenant_id in (:tenant_a, :tenant_b);
update public.tenant_subscriptions set paid_until = null where tenant_id in (:tenant_a, :tenant_b);

-- ===========================================================================
-- 1. Only an open console session reads or writes
-- ===========================================================================
select is(pg_temp.r('home', '{}', 'nobody') ->> 'status', 'none', 'no session: nothing is read');
select is(pg_temp.r('home', '{}', 'nobody') ? 'product_id', false, 'and the Product ID is not given');
insert into app_auth.console_sessions (user_id, token_hash, step) select user_id, pg_temp.h('half'), 'email' from adm limit 1;
select is(pg_temp.r('home', '{}', 'half') ->> 'status', 'none', 'a sign-in that is not finished reads nothing');
select is(pg_temp.d('set_branches', '{"allowed_branches": 5}', :'org_a', 'half'), 'signed_out', 'and changes nothing');
set local role authenticated;
select is(pg_temp.try($$ select public.console_read('x', '1.1.1.1', 'x', 'home', '{}') $$), '42501', 'a company person cannot call the reading door');
select is(pg_temp.try($$ select public.console_action('x', '1.1.1.1', 'x', 'remove', null, '{}') $$), '42501', 'nor the action door');
reset role;
select is(pg_temp.r('home') ->> 'status', 'open', 'an open session reads');
select is((select pg_temp.r('home') ->> 'product_id' = product_id from public.product_identity), true, 'and its header can show the Product ID');

-- ===========================================================================
-- 2. The main table: the 24.6 columns, nothing else
-- ===========================================================================
create function pg_temp.rows(p_args jsonb default '{}') returns setof jsonb language sql as $$ select jsonb_array_elements(pg_temp.r('home', p_args) -> 'rows') $$;
create function pg_temp.row(p_org text) returns jsonb language sql as $$ select x from pg_temp.rows() x where x ->> 'organisation_id' = p_org $$;
select is((select string_agg(k, ',' order by k) from jsonb_object_keys(pg_temp.row(:'org_a')) k),
          'latest_payment,name,next_term,organisation_id,plan,status,subscriber_since,term_end,term_start,today', 'each row has the columns of 24.6 and nothing more');
select is(jsonb_array_length(pg_temp.r('home') -> 'rows'), (select count(*)::int from public.tenants), 'one row per company');
select is(pg_temp.row(:'org_a') ->> 'subscriber_since', null, 'a start nobody gave is empty, not guessed');
select is(pg_temp.d('add_term', jsonb_build_object('term_start', '2020-04-01', 'term_end', '2021-03-31', 'reason', 'First year'), :'org_a'), 'ok', 'a past term');
select is(pg_temp.d('add_term', jsonb_build_object('term_start', current_date - 100, 'term_end', current_date + 200, 'reason', 'This year'), :'org_a'), 'ok', 'the running term');
select is(pg_temp.d('add_term', jsonb_build_object('term_start', current_date + 201, 'term_end', current_date + 500, 'reason', 'Next year'), :'org_a'), 'ok', 'the next term');
select is(pg_temp.d('add_term', jsonb_build_object('term_start', current_date - 10, 'term_end', current_date + 20, 'reason', 'One month'), :'org_b'), 'ok', 'a short term for the other company');
select is(pg_temp.row(:'org_a') ->> 'term_end', (current_date + 200)::text, 'the end date is the running term''s');
select is(pg_temp.row(:'org_a') ->> 'subscriber_since', '2020-04-01', 'subscriber since is the very first start');
select is(pg_temp.row(:'org_a') -> 'next_term' ->> 'term_start', (current_date + 201)::text, 'a term already bought for later is named');
select is((select string_agg(x ->> 'organisation_id', ',') from (select x from pg_temp.rows() x limit 2) q), :'org_b' || ',' || :'org_a', 'the soonest end date comes first');
select is((select count(*)::int from pg_temp.rows('{"ending": "30"}')), 1, 'filter: ends within 30 days');
select is((select count(*)::int from pg_temp.rows(jsonb_build_object('q', substr(:'org_b', 1, 6)))), 1, 'search by Organisation ID');
select is((select count(*)::int from pg_temp.rows(jsonb_build_object('q', (select lower(substr(display_name, 1, 8)) from public.tenants where id = :tenant_b)))), 1, 'search by name, any case');
select is((select count(*)::int from pg_temp.rows('{"q": "%"}')), 0, 'a percent sign is just a letter in a search');
select is((select count(*)::int from pg_temp.rows('{"status": "suspended"}')), 0, 'filter: status');
select is((select count(*)::int from pg_temp.rows('{"plan": "full"}')), 2, 'filter: plan');
select is(pg_temp.r('home') ->> 'total', '2', 'the number of companies');
select is(jsonb_array_length(pg_temp.r('home', '{"page": 2}') -> 'rows'), 0, 'pages of 25');

-- ===========================================================================
-- 3. Every write needs a second step from the last 5 minutes
-- ===========================================================================
update app_auth.console_sessions set second_step_at = now() - interval '5 minutes' where token_hash = pg_temp.h('tok');
select is(pg_temp.d(a, '{}', :'org_a'), 'second_step', a || ' waits for a fresh second step')
from unnest(array['change_plan', 'set_override', 'set_branches', 'set_appointments', 'set_state', 'record_payment', 'reverse_payment', 'set_sms_price', 'remove',
                  'set_sms_default', 'set_plan', 'add_term', 'change_term', 'top_up', 'correct', 'add_template', 'switch_template', 'save_settings', 'onboard',
                  'support', 'reset_admin']) a;
update app_auth.console_sessions set second_step_at = now() where token_hash = pg_temp.h('tok');

-- ===========================================================================
-- 4. Every old /platform action works here and is logged with who, company, address and device
-- ===========================================================================
select is(pg_temp.d('set_branches', '{"allowed_branches": 40}', :'org_a'), 'ok', 'branches');
select is(pg_temp.d('set_branches', '{"allowed_branches": 40}', '1000000001'), 'not_found', 'an unknown Organisation ID changes nothing');
select ok((select actor_user_id = (select user_id from adm where email = 'admin.one@test.invalid') and about_tenant_id = :tenant_a and ip_address = '10.0.0.1' and device = 'Chrome on Windows'
           from public.platform_activity_log where action = 'platform.subscription.branches'), 'the log says who, which company, from where and on what');
select is(pg_temp.d('set_appointments', '{"on": true}', :'org_a'), 'ok', 'Appointments add-on');
select is(pg_temp.d('set_override', '{"module_key": "leads", "state": "off", "reason": "Not needed"}', :'org_a'), 'ok', 'a part switched off for one company');
select is(pg_temp.d('change_plan', '{"plan_key": "core"}', :'org_a'), 'ok', 'a lower plan');
select is(pg_temp.d('record_payment', jsonb_build_object('amount', '900.50', 'paid_on', current_date, 'method', 'Bank transfer', 'reference', 'UTR 5512',
  'period_from', current_date - 10, 'period_to', current_date + 20, 'request_key', 'aa000000-0000-4000-8000-000000000001'), :'org_b'), 'ok', 'a payment');
select is(pg_temp.d('record_payment', jsonb_build_object('amount', '900.50', 'paid_on', current_date, 'method', 'Card', 'reference', '4111-1111-1111-1111',
  'period_from', current_date - 10, 'period_to', current_date + 20, 'request_key', 'aa000000-0000-4000-8000-000000000002'), :'org_b'), 'card_number', 'a card number is refused, with the reason');
select is(pg_temp.row(:'org_b') -> 'latest_payment' ->> 'paid_on', current_date::text, 'the main table shows the latest payment date');
select is((select concat_ws(' ', x ->> 'amount', x ->> 'currency', x ->> 'reference', x ->> 'plan', x ->> 'status', x ->> 'recorded_by')
           from jsonb_array_elements(pg_temp.r('payments', jsonb_build_object('org', :'org_b')) -> 'payments') x where x ->> 'reference' = 'UTR 5512'),
          '900.50 INR UTR 5512 Full recorded First Admin', '"Show all": amount, currency, reference, plan paid for, status and who recorded it');
select is(pg_temp.d('reverse_payment', jsonb_build_object('reason', 'Bounced', 'request_key', 'aa000000-0000-4000-8000-000000000003',
  'payment_id', (select id from public.subscription_payments where request_key = 'aa000000-0000-4000-8000-000000000001')), :'org_b'), 'ok', 'a payment reversed');
select is((select x ->> 'status' from jsonb_array_elements(pg_temp.r('payments', jsonb_build_object('org', :'org_b')) -> 'payments') x where x ->> 'reference' = 'UTR 5512' and x ->> 'kind' = 'payment'), 'reversed', 'and shown as reversed');
select isnt(pg_temp.row(:'org_b') -> 'latest_payment' ->> 'paid_on', current_date::text, 'a reversed payment is not the latest payment');
select is(pg_temp.d('set_sms_price', '{"price": "0.25", "request_key": "aa000000-0000-4000-8000-000000000004"}', :'org_a'), 'ok', 'SMS price for one company');
select is(pg_temp.d('set_sms_default', '{"price": "0.30"}'), 'ok', 'the usual SMS price');
select is(pg_temp.d('set_plan', '{"plan_key": "growth", "name": "Growth", "branches_included": 5}'), 'ok', 'a plan is edited');
select is(pg_temp.d('top_up', '{"credits": 500, "note": "January", "amount": "125", "reference": "UTR 9", "request_key": "aa000000-0000-4000-8000-000000000005"}', :'org_a'), 'ok', 'SMS credits added');
select is((select amount || ' ' || currency_code || ' ' || reference from public.sms_credit_entries where request_key = 'aa000000-0000-4000-8000-000000000005'), '125.00 INR UTR 9', 'with the amount and reference of the payment');
select is(pg_temp.d('top_up', '{"credits": 500, "note": "January", "reference": "4111111111111111", "request_key": "aa000000-0000-4000-8000-000000000015"}', :'org_a'), 'card_number', 'never a card number');
select is(pg_temp.d('correct', jsonb_build_object('credits', 100, 'direction', 'minus', 'note', 'Typed wrong', 'request_key', 'aa000000-0000-4000-8000-000000000006',
  'entry_id', (select id from public.sms_credit_entries where request_key = 'aa000000-0000-4000-8000-000000000005')), :'org_a'), 'ok', 'a credit entry corrected');
select is(pg_temp.d('correct', '{"credits": 100, "direction": "minus", "note": "x", "request_key": "aa000000-0000-4000-8000-000000000016"}', :'org_a'), 'entry_not_found', 'an error comes back as plain words, not a failure');
select is(pg_temp.d('add_template', '{"event_key": "rating_link", "language": "en", "dlt_template_id": "110012345678", "body": "Please rate us: {#url#}"}'), 'ok', 'an SMS text added');
select is(pg_temp.d('switch_template', jsonb_build_object('template_id', (select id from public.sms_templates where dlt_template_id = '110012345678'), 'is_active', false)), 'ok', 'and switched off');
select is(pg_temp.d('save_settings', '{"display_name": "Test Name A", "legal_name": "Test Legal A", "currency_code": "INR", "time_zone": "Asia/Kolkata", "phone_country_code": "+91", "sign_in_method": "password", "idle_sign_out_minutes": 120, "is_own_password_change_allowed": true}', :'org_a'), 'ok', 'company settings');
select is(pg_temp.d('save_settings', '{"display_name": "Test Name A", "legal_name": "Test Legal A", "currency_code": "XXX", "time_zone": "Asia/Kolkata", "phone_country_code": "+91", "sign_in_method": "password", "idle_sign_out_minutes": 120, "is_own_password_change_allowed": true}', :'org_a'), 'region', 'a currency that is not on the list is refused');
select is(pg_temp.d('set_state', '{"status": "suspended", "reason": "Not paid"}', :'org_b'), 'ok', 'suspend');
select is(pg_temp.d('set_state', '{"status": "active", "reason": "Paid"}', :'org_b'), 'ok', 'reactivate');
select is(pg_temp.d('set_state', '{"status": "suspended", "reason": "Leaving"}', :'org_b'), 'ok', 'suspend again');
select is(pg_temp.d('set_state', '{"status": "scheduled_for_removal", "reason": "Leaving"}', :'org_b'), 'ok', 'schedule the removal');
select is(pg_temp.d('remove', '{"confirm_name": "x", "reason": "Left"}', :'org_b'), 'too_early', 'removal keeps its 7-day wait');
select is(pg_temp.r('company', jsonb_build_object('org', :'org_b')) -> 'company' ->> 'removal_days_left', '7', 'and the page says how many days are left');
create temp table onb as select public.console_action(pg_temp.h('tok'), '10.0.0.1', 'x', 'onboard', null, jsonb_build_object('request_key', gen_random_uuid(), 'legal_name', 'Console Made Ltd',
  'currency_code', 'INR', 'time_zone', 'Asia/Kolkata', 'phone_country_code', '+91', 'plan_key', 'growth', 'billing_cycle', 'yearly', 'allowed_branches', 2, 'paid_until', current_date + 365,
  'owner_name', 'New Owner', 'owner_mobile', '9876500099', 'owner_email', 'new.owner@test.invalid')) as r;
select ok((select r ->> 'outcome' = 'ok' and length(r ->> 'token') > 30 and r ->> 'organisation_id' ~ '^[0-9]{10}$' from onb), 'a company is created, with its Owner''s one-time link');
select ok(not (select r ?| array['owner_mobile', 'owner_email', 'owner_name'] from onb), 'and nothing personal comes back');
select is(pg_temp.d('onboard', jsonb_build_object('request_key', gen_random_uuid(), 'legal_name', 'Console Twice Ltd', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata', 'phone_country_code', '+91',
  'plan_key', 'growth', 'billing_cycle', 'yearly', 'allowed_branches', 2, 'paid_until', current_date + 365, 'owner_name', 'Same Person', 'owner_mobile', '9876500098',
  'owner_email', 'New.Owner@test.invalid')), 'email_in_use', 'an email that belongs to someone already is refused, with the reason');
select is((select count(*)::int from public.tenants where legal_name = 'Console Twice Ltd'), 0, 'and no half-made company stays');
select ok((select x ->> 'subscriber_since' is not null and x ->> 'plan' = 'Growth' from pg_temp.rows() x where x ->> 'name' = 'Console Made Ltd'), 'it is on the main table with its first term');

-- ===========================================================================
-- 5. Support access: Organisation ID + User ID + reason, no list, in the company's own trail
-- ===========================================================================
select user_number as num from public.staff_profiles where id = :a_reception \gset
create function pg_temp.sup(p_do text, p_org text, p_num text, p_reason text default 'Called us, ticket 12') returns jsonb language sql as $$
  select public.console_action(pg_temp.h('tok'), '10.0.0.1', 'x', 'support', p_org, jsonb_build_object('do', p_do, 'user_number', p_num, 'reason', p_reason)) $$;
select is(pg_temp.sup('suspend', :'org_a', :'num', '') ->> 'outcome', 'reason_needed', 'a reason is required');
select is(pg_temp.sup('suspend', :'org_b', :'num') ->> 'outcome', 'person_not_found', 'the User ID must belong to that company');
select is(pg_temp.sup('suspend', :'org_a', '12345678') ->> 'outcome', 'person_not_found', 'an unknown User ID');
select is(pg_temp.sup(x, :'org_a', :'num') ->> 'outcome', 'ok', 'support: ' || x) from unnest(array['suspend', 'unsuspend', 'force_password', 'cancel_force_password', 'sign_out_everywhere', 'reset_two_factor', 'link', 'disable', 'reenable']) x;
select is(pg_temp.sup('unblock', :'org_a', :'num') ->> 'outcome', 'not_possible', 'an account that is not locked cannot be unlocked');
update public.staff_profiles set status = 'locked' where id = :a_reception;
select is(pg_temp.sup('unblock', :'org_a', :'num') ->> 'outcome', 'ok', 'support: unblock');
select ok((select r ->> 'outcome' = 'ok' and (select string_agg(k, ',' order by k) from jsonb_object_keys(r) k) = 'expires_at,outcome,token' from pg_temp.sup('link', :'org_a', :'num') r), 'a link comes back with nothing about the person');
select ok((select count(*) >= 11 and bool_and(new_values ->> 'reason' = 'Called us, ticket 12' and actor_kind = 'super_admin') from public.activity_log
           where tenant_id = :tenant_a and action = 'access.staff.helped' and record_id = :a_reception), 'the company''s own trail shows each one with the reason');
select ok((select count(*) >= 11 from public.platform_activity_log where action = 'console.support.used' and about_tenant_id = :tenant_a and new_values ->> 'reason' = 'Called us, ticket 12'), 'and so does the console''s');

-- ===========================================================================
-- 6. Another Product Admin's lost sign-in; the other pages
-- ===========================================================================
select pg_temp.open_session('two', 'admin.two@test.invalid');
select is(pg_temp.d('reset_admin', jsonb_build_object('admin', (select user_id from adm where email = 'admin.one@test.invalid'), 'reason', 'Myself')), 'self', 'nobody resets their own sign-in');
select is(pg_temp.d('reset_admin', jsonb_build_object('admin', (select user_id from adm where email = 'admin.two@test.invalid'), 'reason', 'Lost phone')), 'ok', 'another Product Admin''s, yes');
select is(pg_temp.r('home', '{}', 'two') ->> 'status', 'none', 'all their open sessions end at once');
select is(pg_temp.r('activity') -> 'entries' -> 0 ->> 'action', 'console.admin.reset', 'Console activity shows it first');
select ok((select bool_and(x ? 'who' and x ? 'at' and x ? 'ip' and x ? 'device' and x ? 'company') from jsonb_array_elements(pg_temp.r('activity') -> 'entries') x), 'with who, when, address, device and company');
select is(jsonb_array_length(pg_temp.r('plans') -> 'plans'), 3, 'the plans page');
select ok(jsonb_array_length(pg_temp.r('sms_texts') -> 'texts') >= 1, 'the SMS texts page');
select ok(pg_temp.r('company', jsonb_build_object('org', :'org_a')) -> 'company' ->> 'legal_name' = 'Test Legal A', 'the company page');
select is(pg_temp.r('company', '{"org": "1000000001"}') ->> 'company', null, 'an unknown company');
select is((select string_agg(distinct m[1], ',') from regexp_matches((pg_temp.r('company', jsonb_build_object('org', :'org_a')) #- '{company,modules}')::text, '(.{0,30}(?:mobile|email|customer|job_number|full_name).{0,30})', 'gi') m), null, 'the company page holds no person, customer or order');
-- ===========================================================================
-- 7. The company page's numbers: map use by month, extra branches, low credits
-- ===========================================================================
create function pg_temp.co() returns jsonb language sql as $$ select pg_temp.r('company', jsonb_build_object('org', (select organisation_id from public.tenants where legal_name = 'Test Legal A'))) -> 'company' $$;
delete from public.map_usage where tenant_id = :tenant_a;
insert into public.map_usage (tenant_id, used_on, kind, loads) values
  (:tenant_a, date_trunc('month', current_date)::date, 'job_map', 4), (:tenant_a, date_trunc('month', current_date)::date, 'tracking_page', 3),
  (:tenant_a, (date_trunc('month', current_date) - interval '1 month')::date, 'job_map', 9);
select is((select jsonb_object_agg(x ->> 'month', (x ->> 'loads')::int) from jsonb_array_elements(pg_temp.co() -> 'map_months') x),
          jsonb_build_object(to_char(current_date, 'YYYY-MM'), 7, to_char(date_trunc('month', current_date) - interval '1 day', 'YYYY-MM'), 9),
          'map use of this month and of earlier months, every kind of map together');
update public.tenant_subscriptions set plan_id = (select id from public.plans where plan_key = 'core'), billing_cycle = 'yearly', allowed_branches = 5 where tenant_id = :tenant_a;
update public.plans set branches_included = 2, extra_branch_yearly_price = null where plan_key = 'core';
select is(pg_temp.co() ->> 'extra_branch_due', null, 'no price, no amount: nothing is made up');
update public.plans set extra_branch_yearly_price = 100.50 where plan_key = 'core';
select is((pg_temp.co() ->> 'extra_branches') || ' x ' || (pg_temp.co() ->> 'extra_branch_due')::numeric::text, '3 x 301.50', 'extra branches at the plan''s own price');
select is(pg_temp.d('top_up', '{"credits": 1000, "note": "Low test", "request_key": "aa000000-0000-4000-8000-0000000000f1"}', :'org_a'), 'ok', 'a top-up');
select is(pg_temp.co() -> 'sms' ->> 'is_low', 'false', 'plenty left is not marked low');
select is(pg_temp.d('correct', jsonb_build_object('credits', (pg_temp.co() -> 'sms' ->> 'balance')::int - 200, 'direction', 'minus', 'note', 'Down to a fifth', 'request_key', 'aa000000-0000-4000-8000-0000000000f2',
  'entry_id', (select id from public.sms_credit_entries where request_key = 'aa000000-0000-4000-8000-0000000000f1')), :'org_a'), 'ok', 'down to a fifth');
select is(pg_temp.co() -> 'sms' ->> 'is_low', 'true', 'a fifth or less of the last top-up is marked low');
select * from finish();
rollback;
