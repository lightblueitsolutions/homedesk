-- Money module: follow-ups from the re-review of PR 15 (N8: how far back a day can be closed).
begin;
\ir _fixtures.psql

select no_plan();


create function pg_temp.mtry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.88'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', '2000-01-01', 'counted_amount', '0', 'request_key', gen_random_uuid())), 'day_too_early',
  'N8: a day years before the branch had any money cannot be closed');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a) - 32, 'counted_amount', '0', 'request_key', gen_random_uuid())), 'day_too_early',
  'N8: nor a day more than 31 days back with no money of the branch on or before it');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a) - 31, 'counted_amount', '0', 'request_key', gen_random_uuid()) || pg_temp.close_confirmed(:a_branch_parent, app.tenant_today(:tenant_a) - 31)), 'ok',
  'N8: a missed day within the last 31 days can still be closed');
-- Money recorded 40 days ago (an old row, written as the owner) makes that day closable.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, j.id, coalesce(j.trip_id, j.id), 'advance', m.id, false, 1, :a_reception, true,
       app.tenant_today(:tenant_a) - 40, gen_random_uuid(), :a_reception
from public.jobs j, public.payment_modes m
where j.job_number = 'LS-000001' and m.tenant_id = :tenant_a and m.base_key = 'upi';
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a) - 40, 'counted_amount', '0', 'request_key', gen_random_uuid()) || pg_temp.close_confirmed(:a_branch_parent, app.tenant_today(:tenant_a) - 40)), 'ok',
  'N8: a day with the branch''s money on it can always be closed');

select * from finish();
rollback;
