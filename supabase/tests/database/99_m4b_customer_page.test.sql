-- M4B, card TC-P22M4-08 (DL-5913..5915): the customer's page. Orders, payments, ratings and who changed
-- what, each only as far as the person may already see it elsewhere.
begin;
\ir _fixtures.psql

select plan(47);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.history(p_user uuid, p_customer uuid, p_limit integer default 25) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v := public.customer_history(p_customer, p_limit);
  reset role;
  return v;
end;
$$;
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return public.jobs_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.44'::inet, p_action, p_args) -> 'data';
end;
$$;

-- One customer, three orders: a trip of two at the parent location, one at the child location.
create temp table o (what text primary key, id uuid, customer uuid);
grant select on o to authenticated;
with e as (select pg_temp.act(:a_owner, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd, :ws_ls), 'mobile', '9811100091', 'customer_name', 'Asha Example',
  'order_source', 'phone', 'needs_text', 'Two boxes', 'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) as r)
insert into o select case when j ->> 'job_number' like 'PD-%' then 'pd' else 'ls' end, (j ->> 'id')::uuid, (r ->> 'customer_id')::uuid
from e cross join lateral jsonb_array_elements(r -> 'jobs') as j;
with e as (select pg_temp.act(:a_owner, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_child, 'workspace_ids', jsonb_build_array(:ws_ls), 'mobile', '9811100091', 'customer_name', 'Asha Example',
  'order_source', 'phone', 'needs_text', 'At the other place', 'duplicate_reason', 'Another place', 'new_address', jsonb_build_object('address_text', '9 Sample Road', 'pin_code', '682020')))) as r)
insert into o select 'child', (r -> 'jobs' -> 0 ->> 'id')::uuid, (r ->> 'customer_id')::uuid from e;
select pg_temp.act(:a_owner, 'confirm_pending_lead', jsonb_build_object('job_id', o.id)) from o join public.jobs j on j.id = o.id where j.is_pending_lead;
select is((select count(distinct customer)::int from o), 1, 'three orders of one customer');
-- One person works at the child location only.
\set a_child_only '''d1c00000-0000-4000-8000-000000000005'''
update public.staff_branches set is_active = false where staff_id = :a_child_only;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_child_only, :a_branch_child);
create temp view c as select distinct customer as id from o;
grant select on c to authenticated;

-- ---------------------------------------------------------------- who can call it
select ok(not has_function_privilege('anon', 'public.customer_history(uuid, integer)', 'execute'), 'nobody without a sign-in reads it');
select is(pg_temp.history(:b_owner, (select id from c)), null, 'another company gets nothing');
select is(pg_temp.history(:a_field1, (select id from c)), null, 'field staff without an order of this customer get nothing');
select is(pg_temp.history(:a_owner, gen_random_uuid()), null, 'an unknown customer gives nothing');

-- ---------------------------------------------------------------- orders (P1A-131)
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,total}', '3', 'the Super Admin finds every order');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,open}', '3', 'all of them open');
select pg_temp.act(:a_owner, 'cancel_job', jsonb_build_object('job_id', (select id from o where what = 'ls'), 'reason', 'customer_cancelled'));
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,open}', '2', 'a cancelled one is a past order');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,rows,2,is_cancelled}', 'true', 'past orders come after the open ones');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,rows,2,id}', (select id::text from o where what = 'ls'), 'and it is that order');
select ok((pg_temp.history(:a_owner, (select id from c)) #> '{orders,rows,0}') ?& array['job_number', 'workspace_name', 'branch_name', 'stage_name', 'needs_text', 'requested_on'],
  'each line says what, where and how far');
select is(jsonb_array_length(pg_temp.history(:a_owner, (select id from c), 1) #> '{orders,rows}'), 1, 'the list is as long as asked');
select is(pg_temp.history(:a_owner, (select id from c), 1) #>> '{orders,total}', '3', 'and says how many there are');
select is(jsonb_array_length(pg_temp.history(:a_owner, (select id from c), -5) #> '{orders,rows}'), 1, 'a silly length gives one line, no error');
select is(pg_temp.history(:a_child_only, (select id from c)) #>> '{orders,total}', '1', 'a person of the child location sees the order there only');
select is(pg_temp.history(:a_child_only, (select id from c)) #>> '{orders,rows,0,id}', (select id::text from o where what = 'child'), 'and it is that one');

insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, (select id from o where what = 'pd'), :a_field1, 'assigned', :a_owner);
select is(pg_temp.history(:a_field1, (select id from c)) #>> '{orders,total}', '1', 'field staff see their own order of the customer, no other');

-- ---------------------------------------------------------------- payments (P1A-132)
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{payments,count}', '0', 'nothing paid yet');
select pg_temp.login_as(:a_owner);
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'pd'), 'invoice_number', 'INV-M4B1', 'amount', '500', 'request_key', gen_random_uuid()));
select pg_temp.money('record_payment', jsonb_build_object('job_id', (select id from o where what = 'pd'), 'kind', 'final', 'amount', '200', 'request_key', gen_random_uuid(),
  'payment_mode_id', (select m.id from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'upi')));
select pg_temp.money('add_invoice_row', jsonb_build_object('job_id', (select id from o where what = 'child'), 'invoice_number', 'INV-M4B2', 'amount', '90', 'request_key', gen_random_uuid()));
select pg_temp.money('record_payment', jsonb_build_object('job_id', (select id from o where what = 'child'), 'kind', 'final', 'amount', '90', 'request_key', gen_random_uuid(),
  'payment_mode_id', (select m.id from public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'upi')));
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{payments,count}', '2', 'both payments are listed');
select is((pg_temp.history(:a_owner, (select id from c)) #>> '{payments,total}')::numeric, 290::numeric, 'with one total');
select ok((pg_temp.history(:a_owner, (select id from c)) #> '{payments,rows,0}') ?& array['mode', 'kind', 'amount', 'job_number', 'by', 'at'], 'each says how, for which order and who took it');
select is((pg_temp.history(:a_child_only, (select id from c)) #>> '{payments,total}')::numeric, 90::numeric, 'a person of the child location sees the payment there only');
update public.tenant_settings set is_pay_later_on = true where tenant_id = :tenant_a;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, x.id, coalesce(j.trip_id, j.id), k.kind, m.id, m.is_cash_like, k.amount, :a_owner, true, app.money_open_date(:tenant_a, :a_branch_parent), gen_random_uuid(), :a_owner
from o x join public.jobs j on j.id = x.id cross join (values ('tip', 'cash', 20), ('final', 'pay_later', 100)) as k (kind, mode, amount)
join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = k.mode where x.what = 'pd';
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{payments,count}', '4', 'a tip and a Pay Later line are listed too');
select is((pg_temp.history(:a_owner, (select id from c)) #>> '{payments,total}')::numeric, 290::numeric, 'but are not money that came in from the customer');
savepoint tip_put_right;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, corrects_payment_id, reason)
select p.tenant_id, p.branch_id, p.job_id, p.bill_id, 'correction_minus', p.payment_mode_id, p.is_cash_like, p.amount, p.collected_by_staff_id, p.is_desk_collection, p.business_date, gen_random_uuid(), p.created_by, p.id, 'Typed wrong'
from public.payments p where p.tenant_id = :tenant_a and p.kind = 'tip' and p.job_id = (select id from o where what = 'pd');
select is((pg_temp.history(:a_owner, (select id from c)) #>> '{payments,total}')::numeric, 290::numeric, 'a tip put right does not change the total either');
rollback to savepoint tip_put_right;

-- An area switched off for one person at one location wins (batch C).
select is(pg_temp.history(:a_reception, (select id from c)) #>> '{payments,count}', '3', 'the desk of the first location sees the payments there');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
values (:tenant_a, :a_reception, :a_branch_parent, 'money');
select is(pg_temp.history(:a_reception, (select id from c)) #>> '{payments,count}', '0', 'with Money switched off at a location, its payments are gone');
select is(pg_temp.history(:a_reception, (select id from c)) #>> '{orders,rows,0,branch_name}' is not null, true, 'the orders stay');
update public.staff_module_exclusions set is_active = false where staff_id = :a_reception and area = 'money';
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
values (:tenant_a, :a_reception, :a_branch_parent, 'jobs');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.history(:a_reception, (select id from c)) #> '{orders,rows}') r where r ->> 'id' = (select id::text from o where what = 'pd')),
  'with Orders switched off at a location, its orders are gone');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.history(:a_reception, (select id from c)) #> '{payments,rows}') r where r ->> 'job_number' = (select job_number from public.jobs where id = (select id from o where what = 'pd'))),
  'and a payment there no longer names the order');
update public.staff_module_exclusions set is_active = false where staff_id = :a_reception and area = 'jobs';

-- ---------------------------------------------------------------- ratings (P1A-133)
with l as (insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at, used_at)
  values (:tenant_a, (select id from o where what = 'pd'), :a_branch_parent, extensions.digest('m4b-rating', 'sha256'), now() + interval '7 days', now()) returning id)
insert into public.ratings (tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars, comment)
select :tenant_a, (select id from o where what = 'pd'), :a_branch_parent, l.id, 'product_delivery', 2, 5, 'Box was open' from l;
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{ratings,rows,0,comment}', 'Box was open', 'the Super Admin reads the rating');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{ratings,rows,0,lowest_stars}', '2', 'with its lowest star');
select is(pg_temp.history(:a_cashier, (select id from c)) -> 'ratings', 'null'::jsonb, 'a person the company did not name for ratings gets none, not even a number');
update public.tenant_settings set rating_visibility = 'by_role' where tenant_id = :tenant_a;
select is(pg_temp.history(:a_manager, (select id from c)) #>> '{ratings,count}', '1', 'a role with the ratings right reads them');

-- ---------------------------------------------------------------- what was done, and by whom (P1A-134)
select is(pg_temp.history(:a_owner, (select id from c)) ->> 'created_by', (select full_name from public.staff_profiles where id = :a_owner), 'who made the record');
select pg_temp.login_as(:a_reception);
set local role authenticated;
update public.customers set gender = 'female' where id = (select id from c);
insert into public.customer_notes (tenant_id, customer_id, body) values (:tenant_a, (select id from c), 'Secret words');
reset role;
-- The test runs in one moment; in life the record is older than its edits.
alter table public.activity_log disable trigger user;
update public.activity_log set created_at = created_at - interval '1 hour' where record_type = 'customers' and record_id = (select id from c) and action like '%.created';
alter table public.activity_log enable trigger user;
create temp table h as select pg_temp.history(:a_owner, (select id from c)) -> 'changes' as j;
select ok(exists (select 1 from h, jsonb_array_elements(j -> 'rows') r where r ->> 'part' = 'customer' and r ->> 'what' = 'changed' and r -> 'fields' ? 'gender'
                    and r ->> 'by' = (select full_name from public.staff_profiles where id = :a_reception)), 'an edit names what changed and who did it');
select ok(exists (select 1 from h, jsonb_array_elements(j -> 'rows') r where r ->> 'part' = 'note' and r ->> 'what' = 'added'), 'a new note is a line');
select ok(exists (select 1 from h, jsonb_array_elements(j -> 'rows') r where r ->> 'part' = 'address' and r ->> 'what' = 'added'), 'and so is a new address');
select ok((select j::text from h) not like '%Secret words%' and (select j::text from h) not like '%Sample Road%', 'never the words themselves');
select ok(not exists (select 1 from h, jsonb_array_elements(j -> 'rows') r where r -> 'fields' ? 'last_job_at'), 'the system''s own dates are not a change');
select is((select (j ->> 'count')::int from h), (select jsonb_array_length(j -> 'rows') from h), 'the count is the number of lines');

-- Merging brings the other record's orders along and leaves one line.
insert into public.customers (id, tenant_id, mobile, name, source, created_by) values ('d1d00000-0000-4000-8000-0000000000e1', :tenant_a, '9811100092', 'Asha Twice', 'phone', :a_owner);
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok($$ select public.merge_customers((select id from c), 'd1d00000-0000-4000-8000-0000000000e1', 'Same person') $$, 'two records are merged');
reset role;
select ok(exists (select 1 from jsonb_array_elements(pg_temp.history(:a_owner, (select id from c)) #> '{changes,rows}') r where r ->> 'what' = 'merged'), 'the merge is a line of the kept record');

-- Removing the personal details keeps the story without the words.
select pg_temp.act(:a_owner, 'cancel_job', jsonb_build_object('job_id', x.id, 'reason', 'customer_cancelled')) from o x where x.what <> 'ls';
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok($$ select public.anonymise_customer((select id from c), 'Asked for it', 'REMOVE') $$, 'the personal details are removed');
reset role;
select ok(exists (select 1 from jsonb_array_elements(pg_temp.history(:a_owner, (select id from c)) #> '{changes,rows}') r where r ->> 'what' = 'anonymised'), 'with a line that says so');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{orders,total}', '3', 'and the orders are still there');
select is(pg_temp.history(:a_owner, (select id from c)) #>> '{ratings,rows,0,comment}',
  (select comment from public.ratings where job_id = (select id from o where what = 'pd')), 'a rating reads as the rest of HomeDesk shows it');



select * from finish();
rollback;
