-- M4B, card TC-P22M4-08 (DL-5916, DL-5917): the search at the top finds orders by order and bill number.
begin;
\ir _fixtures.psql

select plan(33);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set a_child_only '''d1c00000-0000-4000-8000-000000000005'''

create function pg_temp.find(p_user uuid, p_query text, p_limit integer default 20) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v := public.find_orders(p_query, p_limit);
  reset role;
  return v;
end;
$$;
create function pg_temp.numbers(p jsonb) returns text language sql as $$
  select coalesce(string_agg(r ->> 'job_number', ',' order by r ->> 'job_number'), '') from jsonb_array_elements(p -> 'rows') r
$$;
create function pg_temp.entry(p_branch uuid, p_ws uuid, p_mobile text) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  return (public.jobs_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.45'::inet, 'create_first_entry',
    jsonb_build_object('entry', jsonb_build_object('branch_id', p_branch, 'workspace_ids', jsonb_build_array(p_ws), 'mobile', p_mobile, 'customer_name', 'Asha Example',
      'order_source', 'phone', 'needs_text', 'Two boxes', 'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) #>> '{data,jobs,0,id}')::uuid;
end;
$$;
create temp table o as
select 'parent' as what, pg_temp.entry(:a_branch_parent, :ws_pd, '9811100095') as id
union all select 'child', pg_temp.entry(:a_branch_child, :ws_ls, '9811100096');
alter table o add column number text;
update o set number = j.job_number from public.jobs j where j.id = o.id;
grant select on o to authenticated;
update public.staff_branches set is_active = false where staff_id = :a_child_only;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_child_only, :a_branch_child);
select public.jobs_action((select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid), '198.51.100.45'::inet, 'confirm_pending_lead',
  jsonb_build_object('job_id', o.id)) from o join public.jobs j on j.id = o.id where j.is_pending_lead;
select pg_temp.login_as(:a_owner);
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'parent'), 'invoice_number', 'KL/77-ABC_9', 'amount', '500', 'request_key', gen_random_uuid()));
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'child'), 'invoice_number', 'KL/77-XYZ', 'amount', '90', 'request_key', gen_random_uuid()));

select ok(not has_function_privilege('anon', 'public.find_orders(text, integer)', 'execute'), 'nobody without a sign-in searches');
select is(pg_temp.numbers(pg_temp.find(:a_owner, (select number from o where what = 'parent'))), (select number from o where what = 'parent'), 'an order is found by its number (P1A-137)');
select is(pg_temp.numbers(pg_temp.find(:a_owner, '  ' || (select lower(number) from o where what = 'parent') || ' ')), (select number from o where what = 'parent'), 'in small letters and with spaces around it too');
select ok(pg_temp.numbers(pg_temp.find(:a_owner, (select substr(number, 4) from o where what = 'parent'))) like '%' || (select number from o where what = 'parent') || '%', 'and by its digits alone');
select is(pg_temp.find(:a_owner, (select substr(number, 4) from o where what = 'parent')) #>> '{rows,0,customer_name}' is not null, true, 'with the customer''s name');
select is(pg_temp.numbers(pg_temp.find(:a_owner, 'kl/77-abc_9')), (select number from o where what = 'parent'), 'an order is found by its bill number (P1A-138)');
select is(pg_temp.find(:a_owner, 'kl/77-abc_9') #>> '{rows,0,bill_numbers}', 'KL/77-ABC_9', 'and the bill number that matched is shown');
select is(jsonb_array_length(pg_temp.find(:a_owner, 'KL/77') -> 'rows'), 2, 'a part of a bill number finds both');
select is(jsonb_array_length(pg_temp.find(:a_owner, 'KL/77', 1) -> 'rows'), 1, 'the list is as long as asked');
select is(pg_temp.find(:a_owner, 'KL/77', 1) ->> 'has_more', 'true', 'and says when there are more');
select is(pg_temp.find(:a_owner, 'KL/77') ->> 'has_more', 'false', 'or that there are not');
select is(jsonb_array_length(pg_temp.find(:a_owner, '%%%') -> 'rows'), 0, 'signs with a meaning in the database are only signs');
select is(jsonb_array_length(pg_temp.find(:a_owner, 'ABC%9') -> 'rows'), 0, 'inside a number too');
select is(jsonb_array_length(pg_temp.find(:a_owner, 'KL') -> 'rows'), 0, 'two letters are too few');
select is(jsonb_array_length(pg_temp.find(:a_owner, null) -> 'rows'), 0, 'nothing typed finds nothing');
select is(jsonb_array_length(pg_temp.find(:a_owner, repeat('K', 200)) -> 'rows'), 0, 'a very long text finds nothing');

-- P1A-139: everybody, within their own rights and locations.
select is(pg_temp.numbers(pg_temp.find(:a_child_only, 'KL/77')), (select number from o where what = 'child'), 'a person of the child location finds the order there only');
select is(pg_temp.numbers(pg_temp.find(:a_child_only, (select number from o where what = 'parent'))), '', 'not even by the full number of another one');
select is(pg_temp.numbers(pg_temp.find(:b_owner, 'KL/77')), '', 'another company finds nothing');
select is(pg_temp.numbers(pg_temp.find(:a_field2, (select number from o where what = 'parent'))), '', 'field staff do not find an order that is not theirs');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, (select id from o where what = 'parent'), :a_field2, 'assigned', :a_owner);
select is(pg_temp.numbers(pg_temp.find(:a_field2, (select number from o where what = 'parent'))), (select number from o where what = 'parent'), 'but do find their own');

-- An area switched off for one person at one location wins (batch C).
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_reception, :a_branch_parent, 'money');
select is(pg_temp.numbers(pg_temp.find(:a_reception, 'KL/77')), '', 'with Money switched off at the location, a bill number finds nothing');
select is(pg_temp.numbers(pg_temp.find(:a_reception, (select number from o where what = 'parent'))), (select number from o where what = 'parent'), 'the order number still does');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_reception, :a_branch_parent, 'jobs');
select is(pg_temp.numbers(pg_temp.find(:a_reception, (select number from o where what = 'parent'))), '', 'with Orders switched off there, neither does');

-- The exact number stands first, however many others hold it.
delete from public.staff_module_exclusions where staff_id = :a_reception;
select pg_temp.login_as(:a_owner);
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'parent'), 'invoice_number', '905', 'amount', '10', 'request_key', gen_random_uuid()));
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'child'), 'invoice_number', '90512', 'amount', '10', 'request_key', gen_random_uuid()));
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'child'), 'invoice_number', '42', 'amount', '10', 'request_key', gen_random_uuid()));
update public.jobs set created_at = case id when (select id from o where what = 'parent') then now() - interval '2 days' else now() end where id in (select id from o);
select is(pg_temp.find(:a_owner, '905') #>> '{rows,0,job_number}', (select number from o where what = 'parent'), 'the order with exactly this number comes first, though it is older');
select is(jsonb_array_length(pg_temp.find(:a_owner, '905') -> 'rows'), 2, 'the others follow');
select is(pg_temp.numbers(pg_temp.find(:a_owner, '42')), (select number from o where what = 'child'), 'a short bill number is found when it is typed in full');
select is(jsonb_array_length(pg_temp.find(:a_owner, '90') -> 'rows'), 0, 'a part of one is still too short');
-- One's own order: its bill number works without the money list of the location.
select is(pg_temp.numbers(pg_temp.find(:a_field2, '905')), (select number from o where what = 'parent'), 'the person on the order finds it by its bill number');

-- A trip has one bill: its number finds every order of the trip.
select pg_temp.login_as(:a_owner);
create temp table trip as select (e ->> 'id')::uuid as id from jsonb_array_elements(public.jobs_action((select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid),
  '198.51.100.45'::inet, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd, :ws_ls),
  'mobile', '9811100097', 'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes',
  'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) #> '{data,jobs}') e;
select public.jobs_action((select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid), '198.51.100.45'::inet, 'confirm_pending_lead', jsonb_build_object('job_id', t.id))
from trip t join public.jobs j on j.id = t.id where j.is_pending_lead;
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from trip order by id limit 1), 'invoice_number', 'TRIP/900', 'amount', '500', 'request_key', gen_random_uuid()));
select is(jsonb_array_length(pg_temp.find(:a_owner, 'TRIP/900') -> 'rows'), 2, 'the bill of a trip finds both orders');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, (select id from trip order by id desc limit 1), :a_field2, 'assigned', :a_owner);
select is(pg_temp.find(:a_field2, 'TRIP/900') #>> '{rows,0,id}', (select id from trip order by id desc limit 1)::text, 'and the person on one of them finds that one');
select is(jsonb_array_length(pg_temp.find(:a_field2, 'TRIP/900') -> 'rows'), 1, 'alone');
-- The customer's name needs the right to see customers.
delete from public.role_permissions where permission_key = 'customers.view' and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
select is(pg_temp.find(:a_cashier, 'TRIP/900') #> '{rows,0,customer_name}', 'null'::jsonb, 'no name for someone who may not see customers');

select * from finish();
rollback;
