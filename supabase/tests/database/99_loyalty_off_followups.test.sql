-- Loyalty switched off by plan or override while the company's loyalty settings are still on
-- (P3-M33, cards TC-P3M33-01 to TC-P3M33-05, DL-1840 to DL-1846). Everyday work that is not
-- Loyalty must keep working: completing a job, cancelling a job paid with points or carrying a
-- voucher, cutting an invoice, Pay Later. Loyalty adds nothing new while it is off (no points earned,
-- no late compensation, free delivery not in force) and its own doors stay refused. Two companies.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

-- One action through a server-only door, as the server calls it: 'ok', or the rule key (HINT),
-- else the error code.
create function pg_temp.door(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.84'::inet, p_action, p_args;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
-- The Super admin's door, as the server calls it.
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb default '{}') returns text
language plpgsql as $$
begin
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  return public.platform_tenant_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                                       '10.1.1.1', p_action, p_tenant, p_values) ->> 'outcome';
end;
$$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'request_key', pg_temp.k(),
                            'payment_mode_id', (select m.id from public.payment_modes m join public.jobs j on j.tenant_id = m.tenant_id
                                                where j.job_number = p_number and m.base_key = p_mode)) || p_extra
$$;
-- A new open job (New stage) for a customer, with an invoice of the given amount typed by the
-- company's manager (tenant A: branch manager; tenant B: Owner).
create function pg_temp.new_job(p_tenant uuid, p_number text, p_customer uuid, p_amount text) returns uuid
language plpgsql as $$
declare
  v uuid;
  v_a boolean := p_tenant = 'd1000000-0000-4000-8000-000000000000';
  v_ws uuid := case when v_a then 'd1a00000-0000-4000-8000-000000000002'::uuid
                    else (select w.id from public.workspaces w where w.tenant_id = p_tenant order by w.created_at, w.id limit 1) end;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                           is_pending_lead, stage_id, first_entry_by, created_by)
  values (p_tenant, case when v_a then 'd1b00000-0000-4000-8000-000000000001'::uuid else 'e2b00000-0000-4000-8000-000000000001'::uuid end,
          v_ws, p_number, p_customer, current_date, 'Loyalty off test', false, pg_temp.stage(v_ws, 'new'),
          case when v_a then 'd1c00000-0000-4000-8000-000000000003'::uuid else 'e2c00000-0000-4000-8000-000000000001'::uuid end,
          case when v_a then 'd1c00000-0000-4000-8000-000000000003'::uuid else 'e2c00000-0000-4000-8000-000000000001'::uuid end)
  returning id into v;
  perform pg_temp.door('money_action',
                       case when v_a then 'd1c00000-0000-4000-8000-000000000002'::uuid else 'e2c00000-0000-4000-8000-000000000001'::uuid end,
                       'add_invoice_row', jsonb_build_object('job_id', v, 'invoice_number', 'INV-' || p_number, 'amount', p_amount,
                                                             'request_key', pg_temp.k()));
  return v;
end;
$$;
-- Moves a job to its workspace's Completed stage through the jobs door, the way the screen does.
create function pg_temp.complete(p_user uuid, p_number text) returns text
language sql as $$
  select pg_temp.door('jobs_action', p_user, 'move_job_stage', jsonb_build_object('job_id', pg_temp.job(p_number),
           'stage_id', (select pg_temp.stage(j.workspace_id, 'completed') from public.jobs j where j.job_number = p_number)))
$$;
create function pg_temp.cancel(p_user uuid, p_number text) returns text
language sql as $$
  select pg_temp.door('jobs_action', p_user, 'cancel_job', jsonb_build_object('job_id', pg_temp.job(p_number),
           'reason', 'customer_cancelled', 'reason_text', 'Customer cancelled'))
$$;
create function pg_temp.loyalty(p_tenant uuid) returns jsonb
language sql as $$
  select jsonb_build_object('is_loyalty_on', true, 'earn_percent', '1', 'no_earn_workspace_ids', '[]'::jsonb,
                            'is_earn_on_pay_later', true, 'expiry_months', 12, 'is_voucher_with_points', false,
                            'min_redeem_points', '0')
$$;
create function pg_temp.earned(p_number text) returns numeric
language sql as $$ select coalesce(sum(points), 0) from public.point_entries where job_id = pg_temp.job(p_number) and entry_kind = 'earn' $$;

create temp table c as
  with a as (insert into public.customers (tenant_id, mobile, name, source) values
               (:tenant_a, '9811100841', 'Loyalty Off One', 'phone'),
               (:tenant_a, '9811100842', 'Loyalty Off Two', 'phone'),
               (:tenant_a, '9811100843', 'Loyalty Off Three', 'phone'),
               (:tenant_b, '9811100844', 'Loyalty Off B', 'phone') returning id, tenant_id, mobile)
  select * from a;
create function pg_temp.cust(p_mobile text) returns uuid language sql as $$ select id from c where mobile = app.normalise_phone(p_mobile, '+91') $$;

-- ===========================================================================
-- Set-up while Loyalty is on: settings on, 1% earn, a points-paid bill, a voucher on a job, free
-- delivery, late compensation of 20 points after a 5-minute promise.
-- ===========================================================================

update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select is(pg_temp.door('points_action', :a_owner, 'save_settings', pg_temp.loyalty(:tenant_a)), 'ok', 'company A: loyalty settings on');
select is(pg_temp.door('points_action', :b_owner, 'save_settings', pg_temp.loyalty(:tenant_b)), 'ok', 'company B: loyalty settings on');
select is(pg_temp.door('offers_action', :a_owner, 'save_settings', jsonb_build_object('workspace_id', :ws_ls,
            'promised_minutes', '5', 'compensation_kind', 'points', 'compensation_points', '20', 'needs_approval', false,
            'urgent_surcharge_amount', '50')), 'ok', 'company A: 20 points when later than 5 minutes, given at once; urgent adds 50');
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date,
                                  request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.cust('9811100842'), 'correction_plus', 500, current_date + 100, 'Test batch',
        current_date, gen_random_uuid(), :a_owner);

-- LS-990841: a bill of 300, 100 of it paid with points (to be cancelled while Loyalty is off).
select pg_temp.new_job(:tenant_a, 'LS-990841', pg_temp.cust('9811100842'), '300');
select is(pg_temp.door('points_action', :a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-990841'),
            'points', '100', 'request_key', pg_temp.k())), 'ok', '100 points pay part of LS-990841');
-- LS-990842: a bill of 500 paid with 200 points and 300 cash (its invoice is cut while Loyalty is off).
select pg_temp.new_job(:tenant_a, 'LS-990842', pg_temp.cust('9811100842'), '500');
select is(pg_temp.door('points_action', :a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-990842'),
            'points', '200', 'request_key', pg_temp.k())), 'ok', '200 points pay part of LS-990842');
select is(pg_temp.door('money_action', :a_manager, 'record_payment', pg_temp.pay('LS-990842', 'final', 'cash', '300')), 'ok',
          'the rest in cash');
-- LS-990843: completed while Loyalty is on: earns 1% of 1,000 = 10 points (invoice cut later).
select pg_temp.new_job(:tenant_a, 'LS-990843', pg_temp.cust('9811100841'), '1000');
select is(pg_temp.door('money_action', :a_manager, 'record_payment', pg_temp.pay('LS-990843', 'final', 'upi', '1000')), 'ok',
          'LS-990843 is paid');
select is(pg_temp.complete(:a_manager, 'LS-990843'), 'ok', 'with Loyalty on, a job completes');
select is(pg_temp.earned('LS-990843'), 10.00::numeric, 'and earns 1% (10 points)');
-- LS-990844: a voucher of 100 off is on it (cancelled while Loyalty is off).
select pg_temp.new_job(:tenant_a, 'LS-990844', pg_temp.cust('9811100843'), '1000');
select is(pg_temp.door('vouchers_action', :a_owner, 'save', jsonb_build_object('name', 'Loyalty off voucher', 'kind', 'flat_off',
            'value', '100', 'max_discount', '', 'min_invoice', '', 'workspace_ids', jsonb_build_array(:ws_ls),
            'branch_ids', jsonb_build_array(:a_branch_parent, :a_branch_child), 'audience', 'everyone',
            'named_customer_ids', '[]'::jsonb, 'how_applied', 'staff_picks', 'code', '', 'is_coupon', false,
            'valid_from', now() - interval '1 hour', 'valid_to', now() + interval '30 days', 'weekdays', '[]'::jsonb,
            'time_from', '', 'time_to', '', 'budget', '', 'uses_limit', '', 'per_customer_limit', '',
            'apply_role_ids', '[]'::jsonb)), 'ok', 'the Owner makes a voucher');
select is(pg_temp.door('vouchers_action', :a_manager, 'apply', jsonb_build_object('job_id', pg_temp.job('LS-990844'),
            'voucher_id', (select id from public.vouchers where name = 'Loyalty off voucher'), 'bill_amount', '1000',
            'request_key', pg_temp.k())), 'ok', 'and it is put on LS-990844');
-- Free delivery for customer three in the Lab sample workspace.
select is(pg_temp.door('offers_action', :a_manager, 'add_free_delivery', jsonb_build_object('customer_id', pg_temp.cust('9811100843'),
            'workspace_ids', jsonb_build_array(:ws_ls), 'reason', 'Regular customer', 'request_key', pg_temp.k())), 'ok',
          'customer three has free delivery');
select is(pg_temp.door('money_action', :a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-990844'),
            'amount', '40', 'is_customer_paying', true, 'request_key', pg_temp.k())), 'free_delivery_active',
          'while Loyalty is on, free delivery refuses a delivery fee');
-- LS-990853: marked urgent (bill 400 + 50).
select pg_temp.new_job(:tenant_a, 'LS-990853', pg_temp.cust('9811100841'), '400');
select is(pg_temp.door('offers_action', :a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990853'),
            'is_urgent', true, 'request_key', pg_temp.k())), 'ok', 'LS-990853 is marked urgent');
-- Pay Later on for company A.
select is(pg_temp.door('pay_later_action', :a_owner, 'save_settings', '{"is_on": true, "default_limit": "5000"}'), 'ok',
          'Pay Later is on');
-- LS-990854: 1,000 on Pay Later, completed while Loyalty is on: earns 10 (written off later).
select pg_temp.new_job(:tenant_a, 'LS-990854', pg_temp.cust('9811100841'), '1000');
select is(pg_temp.door('money_action', :a_reception, 'record_payment', pg_temp.pay('LS-990854', 'final', 'pay_later', '1000')), 'ok',
          'LS-990854 goes on Pay Later');
select is(pg_temp.complete(:a_manager, 'LS-990854'), 'ok', 'and completes');
select is(pg_temp.earned('LS-990854'), 10.00::numeric, 'earning 10 points');
-- LS-990855: 100 plus a delivery fee of 30, all paid with 130 points (the fee is waived later).
select pg_temp.new_job(:tenant_a, 'LS-990855', pg_temp.cust('9811100842'), '100');
select is(pg_temp.door('money_action', :a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-990855'),
            'amount', '30', 'is_customer_paying', true, 'request_key', pg_temp.k())), 'ok', 'a delivery fee of 30');
-- (One transaction gives both fee rows the same time; the first is moved a minute back so "the
-- latest fee" is the waiver, as in real use. Same set-up as 97_points.)
set local session_replication_role = replica;
update public.delivery_fees set created_at = created_at - interval '1 minute' where job_id = pg_temp.job('LS-990855');
set local session_replication_role = origin;
select is(pg_temp.door('points_action', :a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-990855'),
            'points', '130', 'request_key', pg_temp.k())), 'ok', '130 points pay LS-990855');
-- LS-990856: 200 on Pay Later, still open (cancelled later).
select pg_temp.new_job(:tenant_a, 'LS-990856', pg_temp.cust('9811100841'), '200');
select is(pg_temp.door('money_action', :a_reception, 'record_payment', pg_temp.pay('LS-990856', 'final', 'pay_later', '200')), 'ok',
          'LS-990856 goes on Pay Later');

-- ===========================================================================
-- Loyalty off for company A (plan override), its loyalty settings still on.
-- ===========================================================================

select is(pg_temp.act('set_override', :tenant_a, '{"module_key": "loyalty", "state": "off", "reason": "Plan change"}'), 'ok',
          'the Super admin switches Loyalty off for company A');
select ok(not app.module_on(:tenant_a, 'loyalty') and app.module_on(:tenant_b, 'loyalty'),
          'Loyalty is off for A only');
select ok((select is_loyalty_on from public.loyalty_settings where tenant_id = :tenant_a),
          'company A''s own loyalty switch is still on');

-- TC-P3M33-01: completing a job (DL-1840).
select pg_temp.new_job(:tenant_a, 'LS-990845', pg_temp.cust('9811100841'), '400');
select is(pg_temp.door('money_action', :a_manager, 'record_payment', pg_temp.pay('LS-990845', 'final', 'cash', '400')), 'ok',
          'a plain job is paid');
select is(pg_temp.complete(:a_manager, 'LS-990845'), 'ok', 'the bug: with Loyalty off, a plain job can be completed');
select ok((select completed_at is not null from public.jobs where job_number = 'LS-990845'), 'it is Completed');
select is(pg_temp.earned('LS-990845'), 0::numeric, 'and earns no points while Loyalty is off');

-- TC-P3M33-02: a late job completes without a compensation (DL-1841).
select pg_temp.new_job(:tenant_a, 'LS-990846', pg_temp.cust('9811100841'), '200');
select is(pg_temp.door('money_action', :a_manager, 'record_payment', pg_temp.pay('LS-990846', 'final', 'cash', '200')), 'ok',
          'a late job is paid');
update public.jobs set dispatched_at = now() - interval '2 hours' where job_number = 'LS-990846';
select is(pg_temp.complete(:a_manager, 'LS-990846'), 'ok', 'a job completed after the promise also completes');
select is((select count(*) from public.compensations where job_id = pg_temp.job('LS-990846')), 0::bigint,
          'and no late compensation is suggested or given while Loyalty is off');
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-990846')), 0::bigint,
          'so no compensation points either');

-- TC-P3M33-03: everyday corrections still settle points and vouchers already given (DL-1842, DL-1843).
select is(pg_temp.cancel(:a_manager, 'LS-990841'), 'ok', 'a job paid partly with points can be cancelled while Loyalty is off');
select is((select coalesce(sum(signed_points), 0) from public.point_entries where job_id = pg_temp.job('LS-990841')
           and entry_kind in ('redeem', 'refund')), 0::numeric, 'and its 100 points go back to the customer');
select isnt(coalesce(current_setting('app.loyalty_followup', true), ''), 'on',
            'the follow-up permission ends with the step that needed it');
select is(pg_temp.door('money_action', :a_manager, 'correct_invoice_row', jsonb_build_object(
            'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-990842') and row_kind = 'invoice'),
            'direction', 'minus', 'amount', '250', 'reason', 'Wrong price', 'request_key', pg_temp.k())), 'ok',
          'an invoice paid partly with points can be cut while Loyalty is off');
select is((select sum(points) from public.point_entries where job_id = pg_temp.job('LS-990842') and entry_kind = 'refund'),
          200.00::numeric, 'and the points paid above the new bill go back (never as cash)');
select is(pg_temp.door('money_action', :a_manager, 'correct_invoice_row', jsonb_build_object(
            'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-990843') and row_kind = 'invoice'),
            'direction', 'minus', 'amount', '500', 'reason', 'Wrong price', 'request_key', pg_temp.k())), 'ok',
          'a Completed job''s invoice can be cut while Loyalty is off');
select is((select sum(points) from public.point_entries where job_id = pg_temp.job('LS-990843') and entry_kind = 'reverse'),
          5.00::numeric, 'and half of its earned points are taken back (books stay right)');
select is(pg_temp.cancel(:a_manager, 'LS-990844'), 'ok', 'a job with a voucher can be cancelled while Loyalty is off');
select is((select count(*) from public.voucher_uses where job_id = pg_temp.job('LS-990844') and entry_kind = 'release'), 1::bigint,
          'and the voucher is released');

-- An urgent surcharge made while Loyalty was on can be taken off while it is off (DL-1847).
select is(pg_temp.due('LS-990853'), 450.00::numeric, '(the job carries a 50 urgent surcharge: 450)');
select is(pg_temp.door('offers_action', :a_manager, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990853'),
            'is_urgent', false, 'reason', 'Customer can wait', 'request_key', pg_temp.k())), 'ok',
          'the manager takes the urgent surcharge off while Loyalty is off');
select is(pg_temp.due('LS-990853'), 400.00::numeric, 'and the bill is 400 again');
select is(pg_temp.door('offers_action', :a_manager, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990853'),
            'is_urgent', true, 'request_key', pg_temp.k())), 'module_off', 'but marking a job urgent stays refused');
select is(pg_temp.door('offers_action', :a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990853'),
            'is_urgent', false, 'reason', 'x', 'request_key', pg_temp.k())), 'ok',
          '(nothing to take off now: answered without a change)');
select is(app.p4_table_module('promoter_pay_lines'), 'loyalty', 'promoter pay lines (referrals) follow Loyalty');
select is(app.p4_table_module('wallet_share_links'), 'loyalty', 'shared prepaid wallet links (memberships) follow Loyalty');

-- TC-P3M33-04: Pay Later is part of Money, not Loyalty (DL-1844).
select pg_temp.new_job(:tenant_a, 'LS-990847', pg_temp.cust('9811100841'), '600');
select is(pg_temp.door('pay_later_action', :a_manager, 'set_limit', jsonb_build_object('customer_id', pg_temp.cust('9811100841'),
            'limit', '5000')), 'ok', 'a Pay Later limit can be set while Loyalty is off');
select is(pg_temp.door('money_action', :a_reception, 'record_payment', pg_temp.pay('LS-990847', 'final', 'pay_later', '600')), 'ok',
          'a bill can go on Pay Later while Loyalty is off');
select is((select pay_later_balance_amount from public.wallets where customer_id = pg_temp.cust('9811100841')), 1800.00::numeric(14,2),
          'the customer owes 600 more on Pay Later (1,800 with the two earlier bills)');
select is(pg_temp.complete(:a_manager, 'LS-990847'), 'ok', 'and the Pay Later job completes');
select is((select pg_get_triggerdef(t.oid) from pg_trigger t where t.tgrelid = 'public.wallet_entries'::regclass
           and t.tgname = 'a1_p4_wallet_loyalty_guard'),
          'CREATE TRIGGER a1_p4_wallet_loyalty_guard BEFORE INSERT ON public.wallet_entries FOR EACH ROW WHEN (((new.bucket <> ''pay_later''::text) AND (new.entry_kind <> ALL (ARRAY[''prepaid_spend''::text, ''prepaid_return''::text])))) EXECUTE FUNCTION app.tg_p4_write_guard(''loyalty'')',
          'a prepaid sale or expiry still follows the Loyalty switch (spending and giving back prepaid money do not, DL-1741)');
select ok(app.p4_attach_write_guards() > 0
          and exists (select 1 from pg_trigger where tgrelid = 'public.wallet_entries'::regclass and tgname = 'a1_p4_wallet_loyalty_guard'),
          'and re-attaching the guards (later migrations) keeps it');
select is(pg_temp.door('pay_later_action', :a_reception, 'record_settlement', jsonb_build_object('customer_id', pg_temp.cust('9811100841'),
            'branch_id', :a_branch_parent, 'payment_mode_id', (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'upi'),
            'amount', '50', 'request_key', pg_temp.k())), 'ok', 'a Pay Later repayment is recorded while Loyalty is off');
select is(pg_temp.cancel(:a_manager, 'LS-990856'), 'ok', 'an open Pay Later job can be cancelled while Loyalty is off');
select is((select count(*) from public.wallet_entries where job_id = pg_temp.job('LS-990856') and entry_kind = 'cancel_reversal'), 1::bigint,
          'and its Pay Later charge is reversed');
select is(pg_temp.door('pay_later_action', :a_owner, 'write_off', jsonb_build_object('customer_id', pg_temp.cust('9811100841'),
            'amount', '1000', 'reason', 'Bad debt', 'request_key', pg_temp.k())), 'ok',
          'the Owner writes off 1,000 of Pay Later while Loyalty is off');
select is((select sum(points) from public.point_entries where job_id = pg_temp.job('LS-990854') and entry_kind = 'reverse'),
          10.00::numeric, 'and the 10 points earned on that Pay Later sale are taken back');
select is(pg_temp.door('money_action', :a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-990855'),
            'is_customer_paying', false, 'reason', 'Fee waived', 'request_key', pg_temp.k())), 'ok',
          'a delivery fee paid with points can be waived while Loyalty is off');
select is((select coalesce(sum(points), 0) from public.point_entries where job_id = pg_temp.job('LS-990855') and entry_kind = 'refund'),
          30.00::numeric, 'and its 30 points go back');
select is(app.p4_table_module('wallets'), null, 'customer wallets follow Money, which is never switched off');
select is(app.p4_table_module('wallet_entries'), null, 'and so do wallet entries (the Pay Later part)');

-- Adding a workspace or linking it to a branch while Loyalty (or the Appointments add-on) is off
-- (DL-1848, review B1: a Core-plan company must finish its setup wizard).
select pg_temp.login_as(:a_owner);
select lives_ok($$ insert into public.workspaces (tenant_id, display_name, job_number_prefix)
                   values ('d1000000-0000-4000-8000-000000000000', 'Loyalty off workspace', 'LW') $$,
                'the Owner adds a workspace while Loyalty is off');
select is((select count(*) from public.compensation_settings s join public.workspaces w on w.id = s.workspace_id
           where w.display_name = 'Loyalty off workspace'), 1::bigint, 'and it gets its empty compensation settings');
update public.tenant_subscriptions set has_appointments_addon = false where tenant_id = :tenant_a;
select pg_temp.login_as(:a_owner);
select lives_ok($$ insert into public.branch_workspaces (tenant_id, branch_id, workspace_id)
                   select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', w.id
                   from public.workspaces w where w.display_name = 'Loyalty off workspace' $$,
                'and links it to a branch while the Appointments add-on is off');
select is((select count(*) from public.appointment_settings s join public.workspaces w on w.id = s.workspace_id
           where w.display_name = 'Loyalty off workspace'), 1::bigint, 'which gets its empty appointment settings');
select is(pg_temp.door('offers_action', :a_owner, 'save_settings', jsonb_build_object('workspace_id',
            (select id from public.workspaces where display_name = 'Loyalty off workspace'), 'promised_minutes', '60',
            'compensation_kind', 'none', 'needs_approval', true, 'urgent_surcharge_amount', '0')), 'module_off',
          'but those settings cannot be changed while Loyalty is off');
select is(coalesce(current_setting('app.p4_default_rows', true), ''), '', 'the default-rows permission ends with its step');
update public.tenant_subscriptions set has_appointments_addon = true where tenant_id = :tenant_a;

-- TC-P3M33-05: free delivery is not in force while Loyalty is off (DL-1845).
select pg_temp.new_job(:tenant_a, 'LS-990848', pg_temp.cust('9811100843'), '100');
select is(pg_temp.door('money_action', :a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-990848'),
            'amount', '40', 'is_customer_paying', true, 'request_key', pg_temp.k())), 'ok',
          'with Loyalty off, a delivery fee can be charged to a free delivery customer');
select is(pg_temp.due('LS-990848'), 140.00::numeric, 'the fee is on the bill');

select set_config('request.jwt.claims', '', true);
update public.free_delivery_entitlements set ends_at = now() + interval '3 days' where customer_id = pg_temp.cust('9811100843');
select is(app.run_free_delivery_alerts(), 0, 'no "free delivery ending" alert while Loyalty is off');
select is((select ending_alert_at from public.free_delivery_entitlements where customer_id = pg_temp.cust('9811100843')), null,
          'so the alert is kept for when Loyalty is back on');

-- Loyalty itself stays read-only while it is off (DL-1846).
select pg_temp.new_job(:tenant_a, 'LS-990852', pg_temp.cust('9811100842'), '100');
select ok(app.points_available(:tenant_a, pg_temp.cust('9811100842')) >= 10, '(customer two still has points)');
select is(pg_temp.door('points_action', :a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-990852'),
            'points', '10', 'request_key', pg_temp.k())), 'module_off', 'points cannot be spent');
select is(pg_temp.door('points_action', :a_owner, 'save_settings', pg_temp.loyalty(:tenant_a)), 'module_off',
          'nor the settings changed');
select is(pg_temp.door('vouchers_action', :a_manager, 'apply', jsonb_build_object('job_id', pg_temp.job('LS-990848'),
            'voucher_id', (select id from public.vouchers where name = 'Loyalty off voucher'), 'bill_amount', '100',
            'request_key', pg_temp.k())), 'module_off', 'nor a voucher put on a job');
select is(pg_temp.door('offers_action', :a_manager, 'add_free_delivery', jsonb_build_object('customer_id', pg_temp.cust('9811100841'),
            'workspace_ids', jsonb_build_array(:ws_ls), 'reason', 'Regular customer', 'request_key', pg_temp.k())), 'module_off',
          'nor free delivery given');
select ok(not has_function_privilege('authenticated', 'app.loyalty_followup_begin()', 'execute')
          and not has_function_privilege('service_role', 'app.loyalty_followup_begin()', 'execute'),
          'nobody can open the follow-up permission from outside the database');

-- ===========================================================================
-- Loyalty back on: earning and compensation come back; two companies stay apart.
-- ===========================================================================

-- Company B: Loyalty stays on while company A's is off; its job earns as usual.
select pg_temp.new_job(:tenant_b, 'PD-990851', pg_temp.cust('9811100844'), '700');
select is(pg_temp.door('money_action', :b_owner, 'record_payment', pg_temp.pay('PD-990851', 'final', 'cash', '700')), 'ok',
          'company B''s job is paid');
select is(pg_temp.complete(:b_owner, 'PD-990851'), 'ok', 'company B''s job completes while A''s Loyalty is off');
select is(pg_temp.earned('PD-990851'), 7.00::numeric, 'and earns its 1% (7 points)');

select is(pg_temp.act('set_override', :tenant_a, '{"module_key": "loyalty", "state": "from_plan"}'), 'ok',
          'the Super admin puts Loyalty back to the plan (Full: on)');
select pg_temp.new_job(:tenant_a, 'LS-990849', pg_temp.cust('9811100841'), '800');
select is(pg_temp.door('money_action', :a_manager, 'record_payment', pg_temp.pay('LS-990849', 'final', 'cash', '800')), 'ok',
          'a new job is paid');
update public.jobs set dispatched_at = now() - interval '2 hours' where job_number = 'LS-990849';
select is(pg_temp.complete(:a_manager, 'LS-990849'), 'ok', 'with Loyalty on, it completes');
select is(pg_temp.earned('LS-990849'), 8.00::numeric, 'and earns 1% again (8 points)');
select is((select status from public.compensations where job_id = pg_temp.job('LS-990849')), 'given',
          'and a late delivery gets its compensation again');
select pg_temp.new_job(:tenant_a, 'LS-990850', pg_temp.cust('9811100843'), '100');
select is(pg_temp.door('money_action', :a_manager, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-990850'),
            'amount', '40', 'is_customer_paying', true, 'request_key', pg_temp.k())), 'free_delivery_active',
          'and free delivery is in force again');

-- Company B's plan without Loyalty (Core): its jobs complete and earn nothing; A is untouched.
update public.tenant_subscriptions set plan_id = (select id from public.plans where plan_key = 'core') where tenant_id = :tenant_b;
select ok(not app.module_on(:tenant_b, 'loyalty') and app.module_on(:tenant_a, 'loyalty'),
          'Loyalty off for company B by its plan, still on for company A');
select pg_temp.new_job(:tenant_b, 'PD-990857', pg_temp.cust('9811100844'), '300');
select is(pg_temp.door('money_action', :b_owner, 'record_payment', pg_temp.pay('PD-990857', 'final', 'cash', '300')), 'ok',
          'company B''s next job is paid');
select is(pg_temp.complete(:b_owner, 'PD-990857'), 'ok', 'with Loyalty off by plan, the job completes');
select is(pg_temp.earned('PD-990857'), 0::numeric, 'and earns nothing');
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is((select count(*) from public.point_entries where tenant_id = :tenant_a), 0::bigint,
          'company B''s Owner reads none of company A''s points');
select is((select count(*) from public.compensations where tenant_id = :tenant_a), 0::bigint,
          'nor its compensations');
reset role;
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*) from public.point_entries where tenant_id = :tenant_b), 0::bigint,
          'company A''s Owner reads none of company B''s points');
reset role;

select * from finish();
rollback;
