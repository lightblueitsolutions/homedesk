-- Customer directory extras (prototype layout match, part D; DL-2200 to DL-2206; card TC-P3M63-01):
-- public.customer_list_extras gives Orders, Points and the Member flag for one page of the directory.
-- It reads only, and only what the person may already see: their own company, the customers the
-- customers table lets them see, the orders the jobs table lets them see; points and member only for
-- loyalty readers while Loyalty is on.
begin;
\ir _fixtures.psql

select no_plan();

\set cust1 '''d1d00000-0000-4000-8000-000000000001'''

create function pg_temp.extras(p_user uuid, p_ids uuid[]) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.customer_list_extras(p_ids);
  perform set_config('role', 'none', true);
  return v;
end;
$$;
-- The orders of a customer a person sees under the jobs table's own row rule.
create function pg_temp.visible_orders(p_user uuid, p_cust uuid[]) returns int
language plpgsql as $$
declare v int;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select count(*) into v from public.jobs j
  where j.customer_id = any (p_cust) and not j.is_pending_lead and j.cancelled_at is null;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
-- One customer's row from the answer.
create function pg_temp.row_of(p jsonb, p_id uuid) returns jsonb
language sql as $$
  select r from jsonb_array_elements(p -> 'rows') r where (r ->> 'id')::uuid = p_id
$$;

-- ---------------------------------------------------------------------------------------------
-- Test data (written directly, triggers off: the subject here is the read, not the writes).
-- Customer X: 2 open orders at the main branch, 1 at the second branch, 1 cancelled, 1 still a
-- pending lead; record Y was merged into X and has 1 order. 640 points; a membership running today.
-- ---------------------------------------------------------------------------------------------
set local session_replication_role = replica;
create temp table ids as select gen_random_uuid() as x, gen_random_uuid() as y, gen_random_uuid() as pkg;
grant select on ids to authenticated;
insert into public.customers (id, tenant_id, mobile, name, source)
select x, :tenant_a, '+919811100771', 'Extras Customer', 'phone' from ids;
insert into public.customers (id, tenant_id, mobile, name, source, status, merged_into_customer_id)
select y, :tenant_a, null, 'Extras Merged', 'phone', 'merged', x from ids;

create function pg_temp.job(p_no text, p_cust uuid, p_branch uuid, p_pending boolean, p_cancelled boolean)
returns void language sql as $$
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                           is_pending_lead, stage_id, cancelled_at, cancel_reason, first_entry_by, created_by)
  select 'd1000000-0000-4000-8000-000000000000', p_branch, w.id, p_no, p_cust, current_date, 'Extras test',
         p_pending, case when p_pending then null else (select s.id from public.workspace_stages s
                                                        where s.workspace_id = w.id and s.tag = 'new') end,
         case when p_cancelled then now() end, case when p_cancelled then 'duplicate' end,
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
  from public.workspaces w
  where w.tenant_id = 'd1000000-0000-4000-8000-000000000000' and w.id = 'd1a00000-0000-4000-8000-000000000002'
$$;
select pg_temp.job('LS-990771', x, :a_branch_parent, false, false) from ids;
select pg_temp.job('LS-990772', x, :a_branch_parent, false, false) from ids;
select pg_temp.job('LS-990773', x, :a_branch_child, false, false) from ids;
select pg_temp.job('LS-990774', x, :a_branch_parent, false, true) from ids;
select pg_temp.job('LS-990775', x, :a_branch_parent, true, false) from ids;
select pg_temp.job('LS-990776', y, :a_branch_parent, false, false) from ids;

insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date,
                                  request_key, created_by)
select :tenant_a, :a_branch_parent, x, 'correction_plus', 640, current_date + 100, 'Test batch', current_date,
       gen_random_uuid(), :a_owner from ids;
insert into public.membership_packages (id, tenant_id, name, kind, prepaid_amount, price_amount)
select pkg, :tenant_a, 'Extras prepaid', 'prepaid_balance', 500, 500 from ids;
insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, prepaid_amount, price_amount,
                                         starts_on, ends_on, request_key, created_by)
select :tenant_a, :a_branch_parent, y, pkg, 500, 500, current_date - 10, current_date + 10, gen_random_uuid(), :a_owner
from ids;
set local session_replication_role = origin;

-- ---------------------------------------------------------------------------------------------
-- Who may call it.
-- ---------------------------------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.customer_list_extras(uuid[])', 'execute'),
          'signed-out visitors cannot call it');
select ok(has_function_privilege('authenticated', 'public.customer_list_extras(uuid[])', 'execute'),
          'signed-in people can call it (it checks them itself)');
select set_config('request.jwt.claims', '', true);
select is(public.customer_list_extras(array[(select x from ids)]), null, 'without a company sign-in it answers nothing');
select throws_ok(format($$select pg_temp.extras(%L, (select array_agg(gen_random_uuid()) from generate_series(1, 201)))$$,
                        :a_owner), '22023', null, 'at most 200 customers at a time');

-- ---------------------------------------------------------------------------------------------
-- Owner, Loyalty module on, loyalty points still switched off: orders and member, no points.
-- ---------------------------------------------------------------------------------------------
update public.loyalty_settings set is_loyalty_on = false where tenant_id = :tenant_a;
create temp table r1 as select pg_temp.extras(:a_owner, array[(select x from ids), (select y from ids)]) as v;
select is((select v ->> 'points_on' from r1), 'false', 'points stay hidden while loyalty points are off');
select is((select v ->> 'members_on' from r1), 'true', 'members show while Loyalty is on');
select is((select (pg_temp.row_of(v, (select x from ids)) ->> 'orders')::int from r1), 4,
          'orders: 3 open + 1 on the merged record; no cancelled order, no pending lead');
select is((select pg_temp.row_of(v, (select x from ids)) -> 'points' from r1), 'null'::jsonb, 'no points figure');
select is((select pg_temp.row_of(v, (select x from ids)) ->> 'is_member' from r1), 'true',
          'member through the merged record''s membership');
select is((select (pg_temp.row_of(v, (select y from ids)) ->> 'orders')::int from r1), 1,
          'the merged record counts only its own orders');

-- Loyalty points on: the balance appears.
set local session_replication_role = replica;
insert into public.loyalty_settings (tenant_id, is_loyalty_on) values (:tenant_a, true)
on conflict (tenant_id) do update set is_loyalty_on = true;
set local session_replication_role = origin;
create temp table r2 as select pg_temp.extras(:a_owner, array[(select x from ids)]) as v;
select is((select v ->> 'points_on' from r2), 'true', 'points show once loyalty points are on');
select is((select (pg_temp.row_of(v, (select x from ids)) ->> 'points')::numeric from r2), 640::numeric, 'balance 640');

-- A membership that ended yesterday is not a member today.
set local session_replication_role = replica;
update public.customer_memberships set ends_on = current_date - 1 where package_id = (select pkg from ids);
set local session_replication_role = origin;
select is((select pg_temp.row_of(pg_temp.extras(:a_owner, array[(select x from ids)]), (select x from ids)) ->> 'is_member'),
          'false', 'an ended membership is not a Member chip');
set local session_replication_role = replica;
update public.customer_memberships set ends_on = current_date + 10 where package_id = (select pkg from ids);
set local session_replication_role = origin;

-- A package switched off later does not take the chip from someone whose membership still runs
-- (Customer 360 still shows them as a member).
set local session_replication_role = replica;
update public.membership_packages set is_active = false where tenant_id = :tenant_a;
set local session_replication_role = origin;
select is((select pg_temp.row_of(pg_temp.extras(:a_owner, array[(select x from ids)]), (select x from ids)) ->> 'is_member'),
          'true', 'a running membership keeps the chip after its package is switched off');

-- Anonymised customers are never listed.
set local session_replication_role = replica;
create temp table anon_c as select gen_random_uuid() as id;
grant select on anon_c to authenticated;
insert into public.customers (id, tenant_id, mobile, name, source, status, anonymised_at)
select id, :tenant_a, null, 'Removed', 'phone', 'anonymised', now() from anon_c;
set local session_replication_role = origin;
select is((select pg_temp.row_of(pg_temp.extras(:a_owner, array[(select id from anon_c)]), (select id from anon_c))),
          null, 'an anonymised customer gets no row');

-- ---------------------------------------------------------------------------------------------
-- Who sees what.
-- ---------------------------------------------------------------------------------------------
-- Reception (View customers: full) reads loyalty like Customer 360 does.
create temp table r3 as select pg_temp.extras(:a_reception, array[(select x from ids)]) as v;
select is((select (pg_temp.row_of(v, (select x from ids)) ->> 'points')::numeric from r3), 640::numeric,
          'reception sees the same points as on Customer 360');

-- Field staff 2 (View customers: own) asks for the seeded customer of their own job and for X.
create temp table r4 as select pg_temp.extras(:a_field2, array[:cust1::uuid, (select x from ids)]) as v;
select is((select jsonb_array_length(v -> 'rows') from r4), 1, 'a person with own customers gets only those');
select ok((select pg_temp.row_of(v, :cust1::uuid) is not null from r4), '... their own job''s customer');
select is((select pg_temp.row_of(v, :cust1::uuid) -> 'points' from r4), 'null'::jsonb,
          'no points for someone who may not read loyalty');
select is((select v ->> 'points_on' from r4), 'false', 'and the Points column stays off for them');
select is((select pg_temp.row_of(v, :cust1::uuid) -> 'is_member' from r4), 'null'::jsonb, 'no member flag either');
select is((select (pg_temp.row_of(v, :cust1::uuid) ->> 'orders')::int from r4),
          pg_temp.visible_orders(:a_field2, app.customer_family_ids(:tenant_a, :cust1)),
          'orders count only the orders they may see');

-- People who see every customer but not every branch's orders: their own count, never more.
select is((select (pg_temp.row_of(pg_temp.extras(:a_cashier, array[(select x from ids)]), (select x from ids)) ->> 'orders')::int),
          pg_temp.visible_orders(:a_cashier, array[(select x from ids), (select y from ids)]),
          'cashier: orders match what the jobs rule lets them see');
select is((select (pg_temp.row_of(pg_temp.extras(:a_verifier, array[(select x from ids)]), (select x from ids)) ->> 'orders')::int),
          pg_temp.visible_orders(:a_verifier, array[(select x from ids), (select y from ids)]),
          'verifier: orders match what the jobs rule lets them see');
select ok(pg_temp.visible_orders(:a_cashier, array[(select x from ids), (select y from ids)]) < 4
          or pg_temp.visible_orders(:a_verifier, array[(select x from ids), (select y from ids)]) < 4,
          'the branch-limited case is really tested (someone sees fewer than the owner''s 4)');

-- The platform's Super admin has no company sign-in here: nothing.
select is(pg_temp.extras(:super_admin, array[(select x from ids)]), null, 'Super admin gets nothing');

-- The other company never sees company A's customers.
select is((select jsonb_array_length(pg_temp.extras(:b_owner, array[(select x from ids), :cust1::uuid]) -> 'rows')), 0,
          'another company''s owner gets nothing for company A''s customers');

-- ---------------------------------------------------------------------------------------------
-- Loyalty module off (plan or Super admin override): points and member are gone.
-- ---------------------------------------------------------------------------------------------
set local session_replication_role = replica;
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason)
values (:tenant_a, 'loyalty', 'off', 'Test off')
on conflict (tenant_id, module_key) do update set override_state = 'off';
set local session_replication_role = origin;
create temp table r5 as select pg_temp.extras(:a_owner, array[(select x from ids)]) as v;
select is((select v ->> 'points_on' from r5) || '/' || (select v ->> 'members_on' from r5), 'false/false',
          'Loyalty off: no Points column and no Member chip');
select is((select (pg_temp.row_of(v, (select x from ids)) ->> 'orders')::int from r5), 4, 'orders still show');

select * from finish();
rollback;
