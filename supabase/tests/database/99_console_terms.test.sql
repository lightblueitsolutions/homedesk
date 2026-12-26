-- Subscription terms and payments (standard 8.1 §24.7): one row per term, every payment tied to its
-- term, "subscriber since" = the first term's start. Cards TC-P24M12-04, -05.
begin;
\ir _fixtures.psql
select plan(141);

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

-- Once there are terms, the end date follows them: the old "Paid until" box is refused, empty or not.
select is(pg_temp.act('set_paid_until', :tenant_b, '{"paid_until": "2029-03-31", "reason": "Two months free"}') ->> 'outcome', 'invalid', 'a typed end date is refused');
select is(pg_temp.act('set_paid_until', :tenant_b, '{"paid_until": null, "reason": "No end"}') ->> 'outcome', 'invalid', 'and so is an emptied one');
-- Reactivating with a date is still possible there; the last term then ends on that day.
select is(pg_temp.act('set_state', :tenant_b, '{"status": "active", "paid_until": "2028-01-15", "reason": "Before the last term"}') ->> 'outcome', 'invalid', 'not with a day before the last term');
select is(pg_temp.act('set_state', :tenant_b, '{"status": "active", "paid_until": "2029-03-31", "reason": "Two months free"}') ->> 'outcome', 'ok', 'with a later one, yes');
select is(pg_temp.terms(:tenant_b), '2027-01-01..2028-01-31 Full, 2028-02-01..2029-03-31 Full', 'and the last term follows');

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

-- A lower plan that waits, and is then cancelled: later terms follow it both ways.
create function pg_temp.plan_of(p_key text) returns uuid language sql as $$ select id from public.plans where plan_key = p_key $$;
update public.subscription_terms set status = 'cancelled' where tenant_id = :tenant_b;
update public.tenant_subscriptions set paid_until = null where tenant_id = :tenant_b;
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date - 30, 'term_end', current_date + 30, 'reason', 'Running')) ->> 'outcome', 'ok', 'a running term');
select is(pg_temp.act('change_plan', :tenant_b, '{"plan_key": "core"}') ->> 'effect', 'later', 'a lower plan from the next cycle');
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date + 31, 'term_end', current_date + 60, 'reason', 'Next')) ->> 'outcome', 'ok', 'the next term');
select is((select string_agg(plan_name, ',' order by term_start) from public.subscription_terms where tenant_id = :tenant_b and status = 'active'), 'Full,Core', 'the next term is on the lower plan');
select is(pg_temp.act('change_plan', :tenant_b, '{"plan_key": "full"}') ->> 'effect', 'kept', 'the change is cancelled');
select is((select string_agg(plan_name, ',' order by term_start) from public.subscription_terms where tenant_id = :tenant_b and status = 'active'), 'Full,Full', 'the next term is on the current plan again');

-- A term entered by mistake is cancelled with a reason, never deleted.
create function pg_temp.first_id(p_tenant uuid, p_n int default 0) returns uuid language sql as $$
  select id from public.subscription_terms where tenant_id = p_tenant and status = 'active' order by term_start offset p_n limit 1 $$;
create function pg_temp.cancel(p_tenant uuid, p_id uuid, p_reason text default 'Wrong company') returns text language sql as $$
  select pg_temp.term('cancel_term', p_tenant, jsonb_build_object('term_id', p_id, 'reason', p_reason)) ->> 'outcome' $$;
create temp table two as select pg_temp.first_id(:tenant_b, 1) as id;
select is(pg_temp.cancel(:tenant_b, (select id from two), ''), 'reason_needed', 'cancelling a term needs a reason');
select is(pg_temp.cancel(:tenant_a, (select id from two)), 'not_found', 'another company''s term is not found');
select is(pg_temp.cancel(:tenant_b, null), 'not_found', 'nor none at all');
select is(pg_temp.cancel(:tenant_b, (select id from two)), 'ok', 'the next term is cancelled');
select is((select paid_until from public.tenant_subscriptions where tenant_id = :tenant_b), current_date + 30, 'the end date is worked out again');
select is((select status from public.subscription_terms where id = (select id from two)), 'cancelled', 'the term stays on record as cancelled');
select is(pg_temp.cancel(:tenant_b, (select id from two)), 'ok', 'the same form sent twice is answered the same way');
select is((select count(*)::int from public.platform_activity_log where action = 'platform.subscription.term_cancelled'), 1, 'and is one line in the log');
select is((select concat_ws(' ', new_values ->> 'term_start', new_values ->> 'term_end', new_values ->> 'reason') from public.platform_activity_log where action = 'platform.subscription.term_cancelled'),
          (current_date + 31) || ' ' || (current_date + 60) || ' Wrong company', 'the log has its days and the reason');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b)), 'ok', 'the last one too');
select is((select paid_until from public.tenant_subscriptions where tenant_id = :tenant_b), null, 'with no term left there is no end date');
-- A payment on the wrong company: reversed first, then its term goes.
select is(pg_temp.pay(:tenant_b, '2027-01-01', '2027-12-31'), 'ok', 'a payment on the wrong company');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b)), 'term_paid', 'a term with a payment that stands is not cancelled');
select is(pg_temp.act('reverse_payment', :tenant_b, jsonb_build_object('reason', 'Wrong company', 'request_key', gen_random_uuid(),
  'payment_id', (select id from public.subscription_payments where term_id = pg_temp.first_id(:tenant_b) and entry_kind = 'payment'))) ->> 'outcome', 'ok', 'it is reversed');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b)), 'ok', 'then the term can go');
select is(pg_temp.terms(:tenant_b), 'none', 'and nothing of it is left running');

-- An end date from before terms existed: it is kept while terms are entered and undone (DL-5610).
create function pg_temp.start_over(p_end date, p_status text default 'active') returns void language sql as $$
  update public.subscription_terms set status = 'cancelled' where tenant_id = 'e2000000-0000-4000-8000-000000000000';
  update public.tenant_subscriptions set paid_until = p_end, end_before_terms = null, status = p_status, pending_plan_id = null, pending_plan_from = null where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$;
create function pg_temp.undo(p_from date) returns text language sql as $$
  select (pg_temp.act('reverse_payment', 'e2000000-0000-4000-8000-000000000000', jsonb_build_object('reason', 'Wrong company', 'request_key', gen_random_uuid(),
    'payment_id', (select p.id from public.subscription_payments p join public.subscription_terms t on t.id = p.term_id and t.status = 'active'
                   where p.tenant_id = 'e2000000-0000-4000-8000-000000000000' and p.entry_kind = 'payment' and p.period_from = p_from))) ->> 'outcome')
    || ' ' || pg_temp.cancel('e2000000-0000-4000-8000-000000000000', (select id from public.subscription_terms where tenant_id = 'e2000000-0000-4000-8000-000000000000' and status = 'active' and term_start = p_from)) $$;
create function pg_temp.ends() returns text language sql as $$
  select coalesce(paid_until::text, 'none') || ' ' || status from public.tenant_subscriptions where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$;
create function pg_temp.hours() returns void language sql as $$ select app.run_subscription_states(); select app.run_subscription_states() $$;
--  (a) ended and read-only; a wrong payment reactivates it; undone: the old end date is back and the hourly run acts on it.
select pg_temp.start_over(current_date - 5, 'read_only');
select is(pg_temp.pay(:tenant_b, current_date, current_date + 364), 'ok', 'a payment on the wrong, ended company');
select is(pg_temp.ends(), (current_date + 364) || ' active', 'runs for a year');
select is(pg_temp.undo(current_date), 'ok ok', 'undone: payment reversed, term cancelled');
select is(pg_temp.ends(), (current_date - 5) || ' active', 'the end date it had is back');
select pg_temp.hours();
select is(pg_temp.ends(), (current_date - 5) || ' read_only', 'and the hourly run stops it again');
--  (b) still running; a wrong next term.
select pg_temp.start_over(current_date + 100);
select is(pg_temp.pay(:tenant_b, current_date + 101, current_date + 465), 'ok', 'a wrong payment for the next year');
select is(pg_temp.undo(current_date + 101) || ', ' || pg_temp.ends(), 'ok ok, ' || (current_date + 100) || ' active', 'undone, the old end date is back');
--  (c) old periods typed in later, one of them wrong, changed or cancelled: the end date does not move.
select is(pg_temp.pay(:tenant_b, current_date - 800, current_date - 436), 'ok', 'an old year');
select is(pg_temp.pay(:tenant_b, current_date - 435, current_date - 71), 'ok', 'and the year after it');
select is(pg_temp.undo(current_date - 800), 'ok ok', 'the first was wrong');
select is(pg_temp.ends(), (current_date + 100) || ' active', 'the end date is not moved');
select is(pg_temp.term('change_term', :tenant_b, jsonb_build_object('term_id', pg_temp.first_id(:tenant_b), 'term_start', current_date - 435, 'term_end', current_date - 80, 'reason', 'Ended sooner')) ->> 'outcome', 'ok', 'an old term is corrected');
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date - 900, 'term_end', current_date - 801, 'reason', 'First year')) ->> 'outcome', 'ok', 'an old term is added');
select pg_temp.hours();
select is(pg_temp.ends(), (current_date + 100) || ' active', 'still the same end date, and still active');
select is(pg_temp.terms(:tenant_b), format('%s..%s Full, %s..%s Full', current_date - 900, current_date - 801, current_date - 435, current_date - 80), 'and no term was stretched to it');
--  A term that takes that day over and is then corrected: the correction is the new end date, for good.
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date - 79, 'term_end', current_date + 100, 'reason', 'This year')) ->> 'outcome', 'ok', 'the running term, to the same day');
select is(pg_temp.term('change_term', :tenant_b, jsonb_build_object('term_id', pg_temp.first_id(:tenant_b, 2), 'term_start', current_date - 79, 'term_end', current_date + 40, 'reason', 'Shorter')) ->> 'outcome', 'ok', 'is made shorter');
select is(pg_temp.ends(), (current_date + 40) || ' active', 'the end date follows');
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date + 41, 'term_end', current_date + 400, 'reason', 'Next')) ->> 'outcome', 'ok', 'a next term');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b, 3)) || ', ' || pg_temp.ends(), 'ok, ' || (current_date + 40) || ' active', 'cancelled: back to the corrected day, not to the old one');
--  A running term is not cancelled from under a later one: that would leave days nobody paid for.
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date + 41, 'term_end', current_date + 400, 'reason', 'Next')) ->> 'outcome', 'ok', 'a next term again');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b, 2)), 'later_term', 'the running term stays while a later one waits');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b, 0)), 'ok', 'an ended one can go');
--  A lower plan waits for the day after the end: when that day moves, it moves along.
select is(pg_temp.act('change_plan', :tenant_b, '{"plan_key": "core"}') ->> 'effect', 'later', 'a lower plan from the next cycle');
create function pg_temp.lower_from() returns int language sql as $$ select pending_plan_from - current_date from public.tenant_subscriptions where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$;
select is(pg_temp.lower_from(), 401, 'after the last term');
select is(pg_temp.term('change_term', :tenant_b, jsonb_build_object('term_id', pg_temp.first_id(:tenant_b, 2), 'term_start', current_date + 41, 'term_end', current_date + 300, 'reason', 'Shorter')) ->> 'outcome', 'ok', 'which is made shorter');
select is(pg_temp.lower_from(), 301, 'the lower plan starts sooner');
select is(pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b, 2)) || ' ' || pg_temp.lower_from(), 'ok 41', 'and again when that term is cancelled');
select is(pg_temp.term('add_term', :tenant_b, jsonb_build_object('term_start', current_date + 41, 'term_end', current_date + 400, 'reason', 'Next')) ->> 'outcome', 'ok', 'a renewal');
select is(pg_temp.lower_from() || ' ' || (select plan_name from public.subscription_terms where id = pg_temp.first_id(:tenant_b, 2)), '41 Core', 'does not put it off');

-- ===========================================================================
-- 2b. Corrections that must not stop, or free, a company (DL-5612). The rules themselves are proven in
--     99_console_terms_random.test.sql; these are the plain cases.
-- ===========================================================================
create function pg_temp.change(p_n int, p_from date, p_to date) returns text language sql as $$
  select pg_temp.term('change_term', 'e2000000-0000-4000-8000-000000000000', jsonb_build_object('term_id', pg_temp.first_id('e2000000-0000-4000-8000-000000000000', p_n),
    'term_start', p_from, 'term_end', p_to, 'reason', 'Put right')) ->> 'outcome' $$;
create function pg_temp.add(p_from date, p_to date) returns text language sql as $$
  select pg_temp.term('add_term', 'e2000000-0000-4000-8000-000000000000', jsonb_build_object('term_start', p_from, 'term_end', p_to, 'reason', 'Another')) ->> 'outcome' $$;
--  An old term typed a year too long, then put right: the end date from before terms stays.
select pg_temp.start_over(current_date + 180);
select is(pg_temp.add(current_date - 500, current_date + 200) || ' ' || pg_temp.change(0, current_date - 500, current_date - 135), 'ok ok', 'an old term is typed too long and put right');
select pg_temp.hours();
select is(pg_temp.ends(), (current_date + 180) || ' active', 'the company keeps the end date it had');
--  A later term cancelled, an older one left: nothing is stretched.
select is(pg_temp.add(current_date - 134, current_date + 400) || ' ' || pg_temp.cancel(:tenant_b, pg_temp.first_id(:tenant_b, 1)), 'ok ok', 'a later term is added and cancelled');
select is(pg_temp.terms(:tenant_b), format('%s..%s Full', current_date - 500, current_date - 135), 'no term is stretched to the old date');
select is(pg_temp.ends(), (current_date + 180) || ' active', 'which is the end date again');
--  Reactivated on the old page with a sooner day: a next term does not bring the later one back.
select is(pg_temp.act('set_state', :tenant_b, jsonb_build_object('status', 'active', 'paid_until', current_date + 90, 'reason', 'Agreed')) ->> 'outcome', 'ok', 'a sooner day is agreed');
select is(pg_temp.add(current_date + 91, current_date + 120) || ' ' || pg_temp.ends(), 'ok ' || (current_date + 120) || ' active', 'the next term ends on its own day');
--  The day typed is the old date itself, and the term runs longer: the term ends on it too.
select pg_temp.start_over(current_date + 180);
select is(pg_temp.add(current_date - 10, current_date + 500), 'ok', 'a longer term');
select is(pg_temp.act('set_state', :tenant_b, jsonb_build_object('status', 'active', 'paid_until', current_date + 180, 'reason', 'Agreed')) ->> 'outcome', 'ok', 'cut to the old date');
select is(pg_temp.terms(:tenant_b) || ', ' || pg_temp.ends(), format('%s..%s Full, %s active', current_date - 10, current_date + 180, current_date + 180), 'the term and the end date say the same day');
--  No end date: old days alone would stop the company, so the running term comes first.
select pg_temp.start_over(null);
select is(pg_temp.add(current_date - 500, current_date - 135), 'running_first', 'an old term alone is refused');
select is(pg_temp.pay(:tenant_b, current_date - 500, current_date - 135), 'running_first', 'and so is a payment for old days alone');
select is(pg_temp.add(current_date - 134, current_date + 231) || ' ' || pg_temp.add(current_date - 500, current_date - 135), 'ok ok', 'the running term first, then the old one');
select is(pg_temp.ends(), (current_date + 231) || ' active', 'and the end date is the running term''s');

-- ===========================================================================
-- 3. Safety
-- ===========================================================================
select is(pg_temp.pay(:tenant_a, '2027-04-01', '2027-04-30', '4111 1111 1111 1111'), 'invalid', 'a card number is refused as a reference');
select is(pg_temp.pay(:tenant_a, '2027-04-01', '2027-04-30', '412345678901'), 'ok', 'a 12-digit bank reference is fine');
select is(app.has_card_number(x), true, 'a card number: ' || regexp_replace(x, '[0-9]', '9', 'g'))
from unnest(array['4111111111111111', 'UPI 4111-1111-1111-1111 ok', '4111.1111.1111.1111', '4111/1111/1111/1111', '12 4111 1111 1111 1111', '3782 822463 10005',
  '4111–1111–1111–1111', '4111_1111_1111_1111', '4111,1111,1111,1111', '4111' || chr(160) || '1111' || chr(160) || '1111' || chr(160) || '1111', '4111—1111 1111‑1111']) x;
select is(app.has_card_number(x), false, 'not a card number: ' || x)
from unnest(array['Covers 2026-01-01 2026-12-31', '01/04/2026-31/03/2027', '01/04/2026–31/03/2027', '2026-01-01_2026-12-31', '20260401 20270331', '412345678901', 'UTR 5512', 'Call +91 98765 43210']) x;
select is((select count(*)::int from generate_series(0, 1500) n where app.has_card_number('Covers ' || (date '2024-01-01' + n) || ' ' || (date '2024-12-31' + n))), 0, 'no pair of days is ever taken for one');
select throws_ok($$ delete from public.subscription_terms $$, '42501', null, 'a term is never deleted');
select throws_ok($$ truncate public.subscription_terms cascade $$, '42501', null, 'nor emptied');

-- A new company gets its first term on the day it is created.
create temp table o as select public.platform_onboard_tenant(pg_temp.sid(), '1.2.3.4', jsonb_build_object('request_key', gen_random_uuid(),
  'legal_name', 'Brand New Ltd', 'currency_code', 'INR', 'time_zone', 'Asia/Kolkata', 'phone_country_code', '+91', 'plan_key', 'growth',
  'allowed_branches', 2, 'paid_until', '2028-01-31', 'owner_name', 'First Owner', 'owner_mobile', '9876500011', 'owner_email', 'first.owner@test.invalid',
  'location_address_line1', '1 Test Road', 'location_city', 'Kochi', 'location_state', 'IN-KL', 'location_postal_code', '682016')) as r;
select is((select r ->> 'outcome' from o), 'ok', 'a company is created');
select is((select term_start = app.tenant_today(tenant_id) and term_end = '2028-01-31' and plan_name = 'Growth' from public.subscription_terms
           where tenant_id = (select (r ->> 'tenant_id')::uuid from o)), true, 'its first term runs from today to the date given');
--  It had no end date before that term: without the term it would run for ever.
create function pg_temp.new_co() returns uuid language sql as $$ select (r ->> 'tenant_id')::uuid from o $$;
select is((select end_before_terms from public.tenant_subscriptions where tenant_id = pg_temp.new_co()), null, 'a company that began with a term has no older end date');
select is(pg_temp.cancel(pg_temp.new_co(), pg_temp.first_id(pg_temp.new_co())), 'first_term', 'its only term is changed, not cancelled');
select is(pg_temp.term('add_term', pg_temp.new_co(), '{"term_start": "2028-02-01", "term_end": "2029-01-31", "reason": "Next year"}') ->> 'outcome', 'ok', 'with a next term');
select is(pg_temp.cancel(pg_temp.new_co(), pg_temp.first_id(pg_temp.new_co(), 1)), 'ok', 'that one can go');
select is((select paid_until from public.tenant_subscriptions where tenant_id = pg_temp.new_co()), '2028-01-31'::date, 'and the end date is the first term''s again');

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
