-- Phase 3 step 7, review B1 of PR 73 (DL-1438): taking the urgent surcharge off a bill already paid
-- with loyalty points gives the points back, and the excess can never leave as cash. Needs the
-- points step (PR 65); without it this file only records a skip.
begin;
\ir _fixtures.psql

select (to_regprocedure('app.points_give_back_over(public.jobs, text, text)') is not null) as has_points \gset

\if :has_points
select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

-- One action through a server-only door, as the server calls it: 'ok', or the rule key (HINT).
create function pg_temp.door(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.96'::inet, p_action, p_args;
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
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;

create temp table cust as
  with c as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100091', 'Urgent Points Customer', 'phone') returning id)
  select id from c;

-- Loyalty points on, the Lab sample collection workspace adds 50 for urgent, 500 points to spend.
select is(pg_temp.door('points_action', :a_owner, 'save_settings', jsonb_build_object('is_loyalty_on', true,
            'earn_percent', '1', 'no_earn_workspace_ids', '[]'::jsonb, 'is_earn_on_pay_later', true, 'expiry_months', 12,
            'is_voucher_with_points', false, 'min_redeem_points', '0')), 'ok', 'loyalty points are on');
select is(pg_temp.door('offers_action', :a_owner, 'save_settings', jsonb_build_object('workspace_id', :ws_ls,
            'promised_minutes', '120', 'compensation_kind', 'none', 'needs_approval', true, 'urgent_surcharge_amount', '50')),
          'ok', 'urgent adds 50 in this workspace');
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date,
                                  request_key, created_by)
select :tenant_a, :a_branch_parent, id, 'correction_plus', 500, current_date + 100, 'Test batch', current_date,
       gen_random_uuid(), :a_owner from cust;

-- An open order of 100, marked urgent (150), paid in full with 150 points.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_ls, 'LS-990901', id, current_date, 'Urgent points test', false,
       (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'new'), :a_reception, :a_reception
from cust;
select is(pg_temp.door('money_action', :a_manager, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('LS-990901'),
            'invoice_number', 'INV-LS-990901', 'amount', '100', 'request_key', gen_random_uuid())), 'ok', 'invoice of 100');
select is(pg_temp.door('offers_action', :a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990901'),
            'is_urgent', true, 'request_key', gen_random_uuid())), 'ok', 'marked urgent');
select is(pg_temp.due('LS-990901'), 150.00::numeric, 'the bill is 150');
update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select is(pg_temp.door('points_action', :a_manager, 'redeem', jsonb_build_object('job_id', pg_temp.job('LS-990901'),
            'points', '150', 'request_key', gen_random_uuid())), 'ok', '150 points pay the whole bill');
select is(pg_temp.due('LS-990901'), 0.00::numeric, 'nothing is left to pay');

-- The surcharge comes off: its 50 points go back at once.
select is(pg_temp.door('offers_action', :a_manager, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-990901'),
            'is_urgent', false, 'reason', 'Customer can wait', 'request_key', gen_random_uuid())), 'ok',
          'the manager takes the surcharge off');
select is((select coalesce(sum(points), 0) from public.point_entries
           where job_id = pg_temp.job('LS-990901') and entry_kind = 'refund'),
          50.00::numeric, 'review B1: the surcharge''s 50 points go back to the customer');
select is(pg_temp.due('LS-990901'), 0.00::numeric, 'so the bill is not paid above its total');
select is(pg_temp.door('money_action', :a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-990901'),
            'kind', 'refund', 'amount', '50', 'reason', 'x', 'request_key', gen_random_uuid(),
            'payment_mode_id', (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'cash'))),
          'more_than_paid', 'and the same 50 cannot be refunded as cash');
update public.sms_templates set is_active = true where event_key = 'otp_points_redeem';

\else
select plan(1);
select skip('The points step (PR 65) is not on this branch yet; DL-1438.', 1);
\endif

select * from finish();
rollback;
