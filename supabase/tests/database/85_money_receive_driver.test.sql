-- Receive cash lists an outside driver who has no branch switched on but took cash here (DL-5413).
begin;
\ir _fixtures.psql

select no_plan();
\set driver '''d1f10000-0000-4000-8000-000000000001'''

create function pg_temp.has_driver(p_user uuid, p_branch uuid) returns boolean
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.money_receive_list(p_branch);
  perform set_config('role', 'none', true);
  if v is null then return null; end if;
  return exists (select 1 from jsonb_array_elements(v -> 'drivers') x where x ->> 'driver_id' = 'd1f10000-0000-4000-8000-000000000001');
end;
$$;

delete from public.external_driver_branches where driver_id = :driver;
select is(pg_temp.has_driver(:a_cashier, :a_branch_parent), false, 'a driver who holds no cash is not listed');

insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_external_driver_id, is_desk_collection, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, app.money_bill_id(j), 'final', m.id, true, 250, :driver, false,
       app.tenant_today(j.tenant_id), gen_random_uuid(), :a_cashier
from public.jobs j
join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'cash'
where j.tenant_id = :tenant_a and j.branch_id = :a_branch_parent order by j.job_number limit 1;

select is(pg_temp.has_driver(:a_cashier, :a_branch_parent), true, 'the driver who took cash on this branch''s order is listed');
select is(pg_temp.has_driver(:a_owner, :a_branch_child), false, 'another branch, whose orders the driver took no money on, does not list them');
select is(pg_temp.has_driver(:a_field1, :a_branch_parent), null, 'a person who may not receive cash reads nothing');

select * from finish();
rollback;
