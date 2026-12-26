-- The cash page shows a person's or driver's cash at one location: where they last took cash (DL-5253).
begin;
\ir _fixtures.psql

select no_plan();
\set driver '''d1f10000-0000-4000-8000-000000000001'''

-- What the cash page says about one holder: 'amount' at that location filter, or null when not listed.
create function pg_temp.shown(p_user uuid, p_branch uuid, p_list text, p_key text, p_id uuid) returns text
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.money_cash_overview(p_branch);
  perform set_config('role', 'none', true);
  return (select coalesce(x ->> 'cash_in_hand', x ->> 'pending') || coalesce(' at ' || (x ->> 'branch_name'), '')
          from jsonb_array_elements(v -> p_list) x where x ->> p_key = p_id::text);
end;
$$;
create function pg_temp.took(p_branch uuid, p_staff uuid, p_driver uuid, p_amount numeric, p_at timestamptz) returns void
language sql as $$
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               collected_by_staff_id, collected_by_external_driver_id, is_desk_collection, business_date, request_key, created_by, created_at)
  select j.tenant_id, p_branch, j.id, app.money_bill_id(j), 'final', m.id, true, p_amount, p_staff, p_driver, false,
         app.tenant_today(j.tenant_id), gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000004', p_at
  from public.jobs j
  join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'cash'
  where j.job_number = 'LS-000001'
$$;
select b.name as parent_name from public.branches b where b.id = :a_branch_parent \gset
select b.name as child_name from public.branches b where b.id = :a_branch_child \gset

-- Field 1 and the outside driver took cash at the first location, then at the second one.
select pg_temp.took(:a_branch_parent, :a_field1, null, 300, now() + interval '1 minute');
select pg_temp.took(:a_branch_child, :a_field1, null, 50, now() + interval '2 minutes');
select pg_temp.took(:a_branch_parent, null, :driver, 200, now() + interval '1 minute');
select pg_temp.took(:a_branch_child, null, :driver, 40, now() + interval '2 minutes');
select c.cash_in_hand_amount as held from app.money_staff_cash(:tenant_a, :a_field1) c \gset
select app.money_driver_cash(:tenant_a, :driver) as pending \gset

select is(pg_temp.shown(:a_owner, null, 'staff', 'staff_id', :a_field1), :'held' || ' at ' || :'child_name',
  'all locations: the person is listed once, where they last took cash');
select is(pg_temp.shown(:a_owner, :a_branch_child, 'staff', 'staff_id', :a_field1), :'held' || ' at ' || :'child_name',
  'that location lists the person with everything they hold');
select is(pg_temp.shown(:a_owner, :a_branch_parent, 'staff', 'staff_id', :a_field1), null,
  'the location where they took cash before does not count the same cash again');
select is(pg_temp.shown(:a_owner, :a_branch_child, 'drivers', 'driver_id', :driver), :'pending', 'the same for an outside driver');
select is(pg_temp.shown(:a_owner, :a_branch_parent, 'drivers', 'driver_id', :driver), null, 'who is not counted twice either');

-- The office corrects the older payment: that is not taking cash, so nobody moves.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id,
                             collected_by_external_driver_id, is_desk_collection, business_date, request_key, created_by, created_at,
                             corrects_payment_id, reason)
select p.tenant_id, p.branch_id, p.job_id, p.bill_id, 'correction_minus', p.payment_mode_id, true, 10, p.collected_by_staff_id,
       p.collected_by_external_driver_id, false, p.business_date, gen_random_uuid(), p.created_by, now() + interval '3 minutes', p.id, 'Counted again'
from public.payments p
where p.branch_id = :a_branch_parent and p.created_at = now() + interval '1 minute'
  and (p.collected_by_staff_id = :a_field1 or p.collected_by_external_driver_id = :driver);
select c.cash_in_hand_amount as held from app.money_staff_cash(:tenant_a, :a_field1) c \gset
select app.money_driver_cash(:tenant_a, :driver) as pending \gset
select is(pg_temp.shown(:a_owner, null, 'staff', 'staff_id', :a_field1), :'held' || ' at ' || :'child_name',
  'a correction of the older payment leaves the person where they last took cash');
select is(pg_temp.shown(:a_owner, :a_branch_child, 'drivers', 'driver_id', :driver), :'pending', 'and the outside driver');

-- Someone who may see only one of the two still finds the cash: never less than before.
delete from public.staff_branches where staff_id = :a_cashier and branch_id = :a_branch_child;
select is(pg_temp.shown(:a_cashier, null, 'staff', 'staff_id', :a_field1), :'held' || ' at ' || :'parent_name',
  'a cashier of the first location only still sees the person, at that location');
select is(pg_temp.shown(:a_cashier, :a_branch_parent, 'staff', 'staff_id', :a_field1), :'held' || ' at ' || :'parent_name',
  'also with that location picked');
select is(pg_temp.shown(:a_cashier, :a_branch_child, 'staff', 'staff_id', :a_field1), null, 'and nothing of the other location');
select is(pg_temp.shown(:b_owner, null, 'staff', 'staff_id', :a_field1), null, 'another company sees nothing of it');

select * from finish();
rollback;
