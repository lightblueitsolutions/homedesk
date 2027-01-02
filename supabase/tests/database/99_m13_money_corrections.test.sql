-- Money corrections do what they say (DL-6043, card TC-P22M13-11): a refund that is corrected, a tip or a driver's
-- pay of a person who is not a driver any more. Two people at the same moment: scripts/db-race-test.mjs, race 49.
begin;
\ir _fixtures.psql

select plan(34);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

-- One action of one of the money doors, as this person: 'ok', or the rule that refused it.
create function pg_temp.act(p_user uuid, p_door text, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I(%L, %L, %L, %L)', p_door, v_session, '198.51.100.96'::inet, p_action,
                   jsonb_build_object('request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return coalesce(nullif(v_hint, ''), v_state || ' ' || sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.job(p_number text) returns uuid language sql security definer as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql security definer as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.new_job(p_number text) returns uuid
language sql as $$
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', p_number,
          'd1d00000-0000-4000-8000-000000000001', app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Correction test', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003') returning id $$;
-- What the customer has paid for the order, all lines together.
create function pg_temp.paid(p_number text) returns numeric
language sql as $$ select coalesce(sum(signed_amount), 0) from public.payments where job_id = pg_temp.job(p_number) $$;
create function pg_temp.line(p_number text, p_kind text) returns uuid
language sql security definer as $$ select id from public.payments where job_id = pg_temp.job(p_number) and kind = p_kind order by created_at, id limit 1 $$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'record_payment', jsonb_build_object(
  'job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode), 'reason', 'Test')) $$;
create function pg_temp.correct(p_line uuid, p_direction text, p_amount text, p_mode text default null) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'correct_payment', jsonb_strip_nulls(jsonb_build_object(
  'payment_id', p_line, 'direction', p_direction, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode), 'reason', 'Typed wrong'))) $$;

-- ------------------------------------------------------------------ a refund typed too high
select pg_temp.new_job('PD-994001');
select is(pg_temp.pay('PD-994001', 'advance', 'cash', '500'), 'ok', 'an advance of 500');
select is(pg_temp.pay('PD-994001', 'refund', 'cash', '300'), 'ok', '300 of it is given back');
select is(pg_temp.correct(pg_temp.line('PD-994001', 'refund'), 'minus', '100'), 'ok', 'only 200 was given back: 100 less');
select is(pg_temp.paid('PD-994001'), 300.00, 'so 300 stays paid, not 100');
select is((select kind || ' ' || signed_amount || ' ' || reason from public.payments where corrects_payment_id = pg_temp.line('PD-994001', 'refund')),
  'correction_plus 100.00 Typed wrong', 'by a line of its own, with the reason');
select is((select amount from public.payments where id = pg_temp.line('PD-994001', 'refund')), 300.00, 'the refund itself never changes');
select is(pg_temp.correct(pg_temp.line('PD-994001', 'refund'), 'minus', '200.01'), 'correction_too_large', 'never less than nothing was given back');
select is(pg_temp.correct(pg_temp.line('PD-994001', 'refund'), 'minus', '200'), 'ok', 'nothing was given back after all');
select is(pg_temp.paid('PD-994001'), 500.00, 'and the whole advance stands again');
select is(pg_temp.correct(pg_temp.line('PD-994001', 'refund'), 'minus', '0.01'), 'correction_too_large', 'there is nothing left of the refund');

-- ------------------------------------------------------------------ a refund typed too low
select pg_temp.new_job('PD-994002');
select is(pg_temp.pay('PD-994002', 'advance', 'upi', '500'), 'ok', 'another advance of 500');
select is(pg_temp.pay('PD-994002', 'refund', 'upi', '200'), 'ok', '200 is given back');
select is(pg_temp.correct(pg_temp.line('PD-994002', 'refund'), 'plus', '300.01'), 'more_than_paid', 'never more than was paid is given back');
select is(pg_temp.correct(pg_temp.line('PD-994002', 'refund'), 'plus', '100', 'cash'), 'ok', '100 more was given back, in cash');
select is(pg_temp.paid('PD-994002'), 200.00, 'so 200 stays paid');
select is((select string_agg(kind || ' ' || amount || ' ' || reason, ', ' order by amount desc) from public.payments
           where job_id = pg_temp.job('PD-994002') and kind = 'refund'), 'refund 200.00 Test, refund 100.00 Typed wrong', 'it is one more refund, with the reason');
select is(pg_temp.correct(pg_temp.line('PD-994002', 'refund'), 'sideways', '1'), 'value_invalid', 'more or less, nothing else');

-- ------------------------------------------------------------------ "more" comes out of the same hands, whoever is on the order now
select pg_temp.new_job('PD-994005');
select is(pg_temp.pay('PD-994005', 'advance', 'cash', '500'), 'ok', 'an advance of 500 at the desk');
select is(pg_temp.pay('PD-994005', 'refund', 'cash', '100'), 'ok', 'the desk gives 100 back');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, pg_temp.job('PD-994005'), :a_owner, 'assigned', :a_owner);
select is(pg_temp.correct(pg_temp.line('PD-994005', 'refund'), 'plus', '50'), 'ok', 'then the person of the desk goes along on the order: 50 more was given back');
select is((select string_agg(distinct is_desk_collection::text || ' ' || collected_by_staff_id, ', ') from public.payments where job_id = pg_temp.job('PD-994005') and kind = 'refund'),
  'true d1c00000-0000-4000-8000-000000000001', 'it still came out of the desk, not out of their own pocket');
select pg_temp.new_job('PD-994006');
insert into public.job_assignments (id, tenant_id, job_id, staff_id, assignment_role, created_by)
values ('d1f90000-0000-4000-8000-000000000006', :tenant_a, pg_temp.job('PD-994006'), :a_field1, 'assigned', :a_owner);
select is(pg_temp.act(:a_owner, 'money_action', 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-994006'), 'kind', 'advance', 'amount', '400',
  'payment_mode_id', pg_temp.mode('cash'), 'collected_by_staff_id', :a_field1)), 'ok', 'a field person takes an advance of 400');
select is(pg_temp.act(:a_owner, 'money_action', 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-994006'), 'kind', 'refund', 'amount', '100',
  'payment_mode_id', pg_temp.mode('cash'), 'collected_by_staff_id', :a_field1, 'reason', 'Test')), 'ok', 'and gives 100 back');
update public.job_assignments set removed_at = now(), removed_by = 'd1c00000-0000-4000-8000-000000000001' where id = 'd1f90000-0000-4000-8000-000000000006';
select is(pg_temp.correct(pg_temp.line('PD-994006', 'refund'), 'plus', '50'), 'ok', 'they are off the order since: 50 more was given back');
select is((select string_agg(distinct is_desk_collection::text || ' ' || collected_by_staff_id, ', ') from public.payments where job_id = pg_temp.job('PD-994006') and kind = 'refund'),
  'false ' || :a_field1, 'out of the cash of that person');

-- ------------------------------------------------------------------ any other payment, as before
select is(pg_temp.correct(pg_temp.line('PD-994002', 'advance'), 'minus', '50'), 'ok', '"less" of an advance');
select is(pg_temp.paid('PD-994002'), 150.00, 'takes it down');
select is(pg_temp.correct(pg_temp.line('PD-994002', 'advance'), 'plus', '50', 'upi'), 'ok', '"more" of an advance');
select is(pg_temp.paid('PD-994002'), 200.00, 'brings it up');

-- ------------------------------------------------------------------ a person who is not a driver any more
select pg_temp.new_job('PD-994003');
insert into public.driver_payouts (id, tenant_id, branch_id, line_kind, staff_id, job_id, calculated_amount, calculation, business_date, request_key, created_by)
select 'd1f90000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, 'payout', sp.id, pg_temp.job('PD-994003'), 80, '{"tips_pass_through": true}', current_date, gen_random_uuid(), :a_owner
from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.tenant_id = :tenant_a and r.is_driver order by sp.id limit 1;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select tenant_id, job_id, staff_id, 'assigned', created_by from public.driver_payouts where id = 'd1f90000-0000-4000-8000-000000000001';
update public.jobs j set driver_staff_id = d.staff_id from public.driver_payouts d where d.id = 'd1f90000-0000-4000-8000-000000000001' and j.id = d.job_id;
select is(pg_temp.act(:a_owner, 'driver_pay_action', 'approve', '{"payout_ids": ["d1f90000-0000-4000-8000-000000000001"], "ids": ["d1f90000-0000-4000-8000-000000000001"]}'), 'ok', 'a driver''s pay of 80 is approved');
update public.staff_profiles set role_id = (select role_id from public.staff_profiles where id = :a_field1)
where id = (select staff_id from public.driver_payouts where id = 'd1f90000-0000-4000-8000-000000000001');
select is((select r.is_driver from public.driver_payouts d join public.staff_profiles sp on sp.id = d.staff_id join public.roles r on r.id = sp.role_id
           where d.id = 'd1f90000-0000-4000-8000-000000000001'), false, 'then the person gets another role');
select is(pg_temp.act(:a_owner, 'driver_pay_action', 'correct', '{"payout_id": "d1f90000-0000-4000-8000-000000000001", "direction": "minus", "amount": "20", "reason": "Typed wrong"}'), 'ok', 'their pay can still be put right');
select is((select sum(calculated_amount) from public.driver_payouts where id = 'd1f90000-0000-4000-8000-000000000001' or corrects_payout_id = 'd1f90000-0000-4000-8000-000000000001'), 60.00, 'and is 60');
select throws_ok($$insert into public.driver_payouts (tenant_id, branch_id, line_kind, staff_id, job_id, calculated_amount, business_date, request_key, created_by)
  select tenant_id, branch_id, 'payout', staff_id, pg_temp.new_job('PD-994004'), 80, business_date, gen_random_uuid(), created_by from public.driver_payouts
  where id = 'd1f90000-0000-4000-8000-000000000001'$$, '23514', null, 'but they get no new driver pay');

select * from finish();
rollback;
