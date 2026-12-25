-- Subscription terms and payments (standard 8.1 §24.7): one row per term, every payment tied to its
-- term, "subscriber since" = the first term's start. Cards TC-P24M12-04, -05.
begin;
\ir _fixtures.psql
select plan(47);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb) returns jsonb language sql as $$
  select public.platform_tenant_action(pg_temp.sid(), '1.2.3.4', p_action, p_tenant, p_values) $$;
create function pg_temp.term(p_action text, p_tenant uuid, p_values jsonb) returns jsonb language sql as $$
  select app.platform_term_action(p_action, p_tenant, p_values) $$;
create function pg_temp.pay(p_tenant uuid, p_from date, p_to date, p_ref text default 'UTR-778') returns text language sql as $$
  select pg_temp.act('record_payment', p_tenant, jsonb_build_object('amount', '1500', 'paid_on', '2027-01-05', 'method', 'Bank transfer',
    'reference', p_ref, 'period_from', p_from, 'period_to', p_to, 'request_key', gen_random_uuid())) ->> 'outcome' $$;
create function pg_temp.terms(p_tenant uuid) returns text language sql as $$
  select coalesce(string_agg(term_start || '..' || term_end || ' ' || plan_name, ', ' order by term_start), 'none')
  from public.subscription_terms where tenant_id = p_tenant and status = 'active' $$;
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;

select pg_temp.login_as(:super_admin);
update public.tenant_subscriptions set paid_until = null where tenant_id in (:tenant_a, :tenant_b);
-- The seeded companies come with a payment each, so with a term: put those aside.
update public.subscription_terms set status = 'cancelled' where tenant_id in (:tenant_a, :tenant_b);

-- ===========================================================================
-- 1. Nothing is guessed; a first payment starts the first term
-- ===========================================================================
select is(pg_temp.terms(:tenant_b), 'none', 'a company nobody gave dates for has no term');
select is(pg_temp.act('set_paid_until', :tenant_b, '{"paid_until": "2027-03-31", "reason": "Agreed by phone"}') ->> 'outcome', 'ok', 'an end date alone is saved');
select is(pg_temp.terms(:tenant_b), 'none', 'an end date alone does not invent a start');
update public.tenant_subscriptions set paid_until = null where tenant_id = :tenant_b;
select is(pg_temp.pay(:tenant_b, '2027-01-01', '2027-12-31'), 'ok', 'a payment for the year');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2027-12-31 Full', 'starts the first term, with the plan of that day');
select is((select (term_id is not null) || ' ' || plan_name || ' ' || currency_code from public.subscription_payments where tenant_id = :tenant_b and period_from >= '2027-01-01'), 'true Full INR',
          'the payment knows its term, the plan paid for and the currency');

-- Another payment inside the term, one that runs past it, and one for the next year.
select is(pg_temp.pay(:tenant_b, '2027-02-01', '2027-02-28'), 'ok', 'a payment inside the term');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2027-12-31 Full', 'changes no term');
select is(pg_temp.pay(:tenant_b, '2027-12-01', '2028-01-31'), 'ok', 'a payment that runs past the end');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2028-01-31 Full', 'moves the end of that term');
select is(pg_temp.pay(:tenant_b, '2028-02-01', '2029-01-31'), 'ok', 'a payment for the next year');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2028-01-31 Full, 2028-02-01..2029-01-31 Full', 'starts the next term');
select is((select paid_until from public.tenant_subscriptions where tenant_id = :tenant_b), '2029-01-31'::date, 'and the company is paid to its end');
select is((select count(distinct term_id)::int from public.subscription_payments where tenant_id = :tenant_b and period_from >= '2027-01-01'), 2, 'four payments, two terms');

-- Moving the end date moves the last term.
select is(pg_temp.act('set_paid_until', :tenant_b, '{"paid_until": "2029-03-31", "reason": "Two months free"}') ->> 'outcome', 'ok', 'the end date is moved');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2028-01-31 Full, 2028-02-01..2029-03-31 Full', 'the last term follows');

-- A reversal belongs to the same term.
select is(pg_temp.act('reverse_payment', :tenant_b, jsonb_build_object('reason', 'Bounced', 'request_key', gen_random_uuid(),
  'payment_id', (select id from public.subscription_payments where tenant_id = :tenant_b and period_from = '2028-02-01'))) ->> 'outcome', 'ok', 'a payment is reversed');
select is((select p.term_id = o.term_id and p.plan_name = o.plan_name and p.currency_code = o.currency_code
           from public.subscription_payments p join public.subscription_payments o on o.id = p.reverses_payment_id where p.tenant_id = :tenant_b and p.period_from >= '2027-01-01'), true,
          'the reversal keeps its term, plan and currency');

-- ===========================================================================
-- 2. Terms added and corrected by the Product Admin
-- ===========================================================================
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2026-04-01", "term_end": "2027-03-31"}') ->> 'outcome', 'reason_needed', 'a term needs a reason');
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2026-04-01", "term_end": "2026-03-31", "reason": "First year"}') ->> 'outcome', 'invalid', 'it cannot end before it starts');
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2026-04-01", "term_end": "2027-03-31", "reason": "First year"}') ->> 'outcome', 'ok', 'a term is added');
select is(pg_temp.terms(:tenant_a), '2026-04-01..2027-03-31 Full', 'with its dates');
select is((select paid_until from public.tenant_subscriptions where tenant_id = :tenant_a), '2027-03-31'::date, 'and sets the end date');
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2027-03-01", "term_end": "2028-03-31", "reason": "Second year"}') ->> 'outcome', 'overlap', 'two terms never overlap');
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2027-04-01", "term_end": "2028-03-31", "reason": "Second year"}') ->> 'outcome', 'ok', 'the next year is added');
select is(pg_temp.term('change_term', :tenant_a, jsonb_build_object('term_id', (select id from public.subscription_terms where tenant_id = :tenant_a and term_start = '2026-04-01'),
  'term_start', '2026-01-01', 'term_end', '2027-03-31', 'reason', 'Joined in January')) ->> 'outcome', 'ok', 'a start date is corrected');
select is(pg_temp.term('change_term', :tenant_a, jsonb_build_object('term_id', (select id from public.subscription_terms where tenant_id = :tenant_a and term_start = '2026-01-01'),
  'term_start', '2026-01-01', 'term_end', '2027-05-31', 'reason', 'Too long')) ->> 'outcome', 'overlap', 'a correction cannot overlap the next term');
select is(pg_temp.term('change_term', :tenant_a, jsonb_build_object('term_id', (select id from public.subscription_terms where tenant_id = :tenant_a and term_start = '2027-04-01'),
  'term_start', '2027-04-01', 'term_end', '2028-06-30', 'reason', 'Three months more')) ->> 'outcome', 'ok', 'the last term is extended');
select is((select paid_until from public.tenant_subscriptions where tenant_id = :tenant_a), '2028-06-30'::date, 'and the end date follows');
select is(pg_temp.term('change_term', :tenant_a, jsonb_build_object('term_id', (select id from public.subscription_terms where tenant_id = :tenant_b limit 1),
  'term_start', '2027-04-01', 'term_end', '2028-06-30', 'reason', 'Wrong company')) ->> 'outcome', 'not_found', 'another company''s term is not found');
select ok((select count(*) = 2 from public.platform_activity_log where action = 'platform.subscription.term_changed'), 'each correction is in the log');

-- A plan change shows on the running and coming terms, never on one that has ended.
update public.subscription_terms set term_start = '2020-01-01', term_end = '2020-12-31' where tenant_id = :tenant_a and term_start = '2026-01-01';
select is(pg_temp.term('add_term', :tenant_a, '{"term_start": "2021-01-01", "term_end": "2027-03-31", "reason": "Middle"}') ->> 'outcome', 'ok', 'a term that covers today');
update public.tenant_subscriptions set plan_id = (select id from public.plans where plan_key = 'core') where tenant_id = :tenant_a;
select is(pg_temp.terms(:tenant_a), '2020-01-01..2020-12-31 Full, 2021-01-01..2027-03-31 Core, 2027-04-01..2028-06-30 Core', 'the ended term keeps the plan it had');

-- ===========================================================================
-- 3. Safety
-- ===========================================================================
select is(pg_temp.pay(:tenant_a, '2027-04-01', '2027-04-30', '4111 1111 1111 1111'), 'invalid', 'a card number is refused as a reference');
select is(pg_temp.pay(:tenant_a, '2027-04-01', '2027-04-30', '412345678901'), 'ok', 'a 12-digit bank reference is fine');
select throws_ok($$ delete from public.subscription_terms $$, '42501', null, 'a term is never deleted');
select throws_ok($$ truncate public.subscription_terms cascade $$, '42501', null, 'nor emptied');

-- A new company gets its first term on the day it is created.
create temp table o as select public.platform_onboard_tenant(pg_temp.sid(), '1.2.3.4', jsonb_build_object('request_key', gen_random_uuid(),
  'legal_name', 'Brand New Ltd', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata', 'phone_country_code', '+91', 'plan_key', 'growth',
  'allowed_branches', 2, 'paid_until', '2028-01-31', 'owner_name', 'First Owner', 'owner_mobile', '9876500011', 'owner_email', 'first.owner@test.invalid')) as r;
select is((select r ->> 'outcome' from o), 'ok', 'a company is created');
select is((select term_start = app.tenant_today(tenant_id) and term_end = '2028-01-31' and plan_name = 'Growth' from public.subscription_terms
           where tenant_id = (select (r ->> 'tenant_id')::uuid from o)), true, 'its first term runs from today to the date given');

-- Who reads terms: the Product Admin all, a company's Super Admin their own, others none; nobody writes directly.
grant select on o to authenticated;
set local role authenticated;
select ok((select count(distinct tenant_id) >= 3 from public.subscription_terms), 'the Product Admin reads every company''s terms');
reset role; select pg_temp.login_as(:a_owner); set local role authenticated;
select is((select count(distinct tenant_id)::int from public.subscription_terms), 1, 'a company''s Super Admin reads only its own');
select is(pg_temp.try($$ insert into public.subscription_terms (tenant_id, plan_name, term_start, term_end) values ('d1000000-0000-4000-8000-000000000000', 'Full', '2030-01-01', '2030-12-31') $$), '42501', 'and writes none');
select is(pg_temp.try($$ update public.subscription_terms set term_end = '2040-01-01' $$), '42501', 'and changes none');
reset role; select pg_temp.login_as(:a_reception); set local role authenticated;
select is((select count(*)::int from public.subscription_terms), 0, 'a receptionist reads none');
reset role; set local role anon;
select is(pg_temp.try($$ select count(*) from public.subscription_terms $$), '42501', 'a visitor cannot read the table at all');
reset role;

-- Removal keeps the terms, as it keeps the payments.
select pg_temp.login_as(:super_admin);
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_a), 'a company''s data is removed');
select ok((select count(*) >= 3 from public.subscription_terms where tenant_id = :tenant_a), 'its terms stay as the money record');
select * from finish();
rollback;
