-- "Remove personal details" waits until the open work is done (DL-6048, card TC-P22M13-16).
begin;
\ir _fixtures.psql

select plan(31);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    perform set_config('role', 'none', true);
    return sqlstate;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

-- Two customers of our own: one with an order and a record that was merged into it, one with only a number on a lead.
insert into public.customers (id, tenant_id, mobile, name, preferred_branch_id) values
  ('d7e00000-0000-4000-8000-000000000001', :tenant_a, '+919822300001', 'Asha One', :a_branch_parent),
  ('d7e00000-0000-4000-8000-000000000002', :tenant_a, '+919822300002', 'Asha Old', :a_branch_parent),
  ('d7e00000-0000-4000-8000-000000000003', :tenant_a, '+919822300003', 'Binu Two', :a_branch_parent),
  ('d7e00000-0000-4000-8000-000000000004', :tenant_a, '+919822300004', 'Chitra Three', :a_branch_parent);
create function pg_temp.order_for(p_id uuid, p_customer uuid, p_number text) returns void language sql as $$
  insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values (p_id, 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', p_number, p_customer,
          app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Two boxes', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003') $$;
create function pg_temp.lead_for(p_id uuid, p_customer uuid, p_mobile text, p_branch uuid, p_owner uuid) returns void language sql as $$
  insert into public.leads (id, tenant_id, branch_id, owner_staff_id, mobile, name, customer_id, source)
  values (p_id, 'd1000000-0000-4000-8000-000000000000', p_branch, p_owner, p_mobile, 'Asha', p_customer, 'import') $$;
create function pg_temp.remove(p_user uuid, p_customer uuid) returns text language sql as $$
  select pg_temp.try_as(p_user, format($q$select public.anonymise_customer(%L, 'Asked to be forgotten', 'REMOVE')$q$, p_customer)) $$;
create function pg_temp.why(p_user uuid, p_customer uuid) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  begin
    perform public.anonymise_customer(p_customer, 'Asked to be forgotten', 'REMOVE');
    v := 'done';
    raise exception 'back' using errcode = 'P0999';
  exception when others then
    v := coalesce(v, sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
create function pg_temp.work(p_user uuid, p_customer uuid) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v := public.customer_open_work(p_customer);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

select pg_temp.order_for('d7e10000-0000-4000-8000-000000000001', 'd7e00000-0000-4000-8000-000000000001', 'QA-000001');
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000001'), 'There is still open work: QA-000001. Finish or cancel it first.', 'refused while an order is open, and the order is named');
select is((select c.name || c.status from public.customers c where c.id = 'd7e00000-0000-4000-8000-000000000001'), 'Asha Oneactive', 'nothing was removed');
select is((select count(*) from public.activity_log l where l.record_id = 'd7e00000-0000-4000-8000-000000000001' and l.action = 'customers.customer.anonymised'), 0::bigint, 'and nothing was logged as removed');
select is(pg_temp.work(:a_owner, 'd7e00000-0000-4000-8000-000000000001') #>> '{work,0,number}', 'QA-000001', 'the page gets the same order');
select is(pg_temp.work(:a_owner, 'd7e00000-0000-4000-8000-000000000001') #>> '{work,0,can_open}', 'true', 'and a link for a person who may open it');

-- A lead with the customer on it, a lead with only the number, and somebody else's lead.
select pg_temp.lead_for('d7e20000-0000-4000-8000-000000000001', 'd7e00000-0000-4000-8000-000000000001', '+919822300091', :a_branch_parent, :a_manager);
select pg_temp.lead_for('d7e20000-0000-4000-8000-000000000003', null, '+919822300003', :a_branch_parent, :a_manager);
select matches(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000001'), 'open work: QA-000001, a lead at .+\. Finish', 'an open lead is named after the order');
select matches(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000003'), 'open work: a lead at ', 'a lead with only their number counts too');
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000004'), 'done', 'a customer without open work is removed as before');
select is(pg_temp.work(:a_owner, 'd7e00000-0000-4000-8000-000000000004'), '{"work": [], "not_shown": 0}'::jsonb, 'and the page says nothing is open');
select is((select l.status || l.mobile from public.leads l where l.id = 'd7e20000-0000-4000-8000-000000000003'), 'new+919822300003', 'the lead was not touched by the refusal');

-- Somebody who may remove details, and works at another location: how much is open, and nothing else about it.
insert into public.role_permissions (tenant_id, role_id, permission_key, is_granted)
select s.tenant_id, s.role_id, 'customers.anonymise', true from public.staff_profiles s where s.id = :a_manager
on conflict (role_id, permission_key) do update set is_granted = true;
select is(pg_temp.work(:a_manager, 'd7e00000-0000-4000-8000-000000000001') #>> '{work,0,number}', 'QA-000001', 'at the location of the order they are told its number');
update public.staff_branches set is_active = false where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id)
select :tenant_a, :a_manager, b.id from public.branches b where b.tenant_id = :tenant_a and b.id <> :a_branch_parent and b.is_active order by b.id limit 1
on conflict (staff_id, branch_id) do update set is_active = true;
update public.leads set owner_staff_id = :a_owner where id = 'd7e20000-0000-4000-8000-000000000001';
select is(pg_temp.work(:a_manager, 'd7e00000-0000-4000-8000-000000000001'), '{"work": [], "not_shown": 2}'::jsonb, 'at another location only how much is open');
select is(pg_temp.why(:a_manager, 'd7e00000-0000-4000-8000-000000000001'), 'There is still open work: 2 that you cannot see. Finish or cancel it first.', 'the removal is refused all the same, and names nothing');
select is((select (w ->> 'not_shown') || jsonb_array_length(w -> 'work')::text from pg_temp.work(:a_owner, 'd7e00000-0000-4000-8000-000000000001') w), '02', 'the Super Admin is told everything');
update public.role_permissions p set is_granted = false from public.staff_profiles s where s.id = :a_manager and p.role_id = s.role_id and p.permission_key = 'customers.anonymise';

-- The work ends: the removal goes through.
update public.leads set status = 'closed_not_interested', closed_reason = 'No longer needed' where id = 'd7e20000-0000-4000-8000-000000000001';
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000001'), 'There is still open work: QA-000001. Finish or cancel it first.', 'a lead that ended is no longer named');
update public.jobs set cancelled_at = now(), cancel_reason = 'other', cancel_reason_text = 'Asked by the customer', cancelled_by = :a_owner where id = 'd7e10000-0000-4000-8000-000000000001';
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000001'), 'done', 'after the order is cancelled the details can be removed');

-- Their second number counts like the first, unless it is the number of somebody else who is a customer.
update public.customers set alternate_phone = '+919822300095' where id = 'd7e00000-0000-4000-8000-000000000004';
select pg_temp.lead_for('d7e20000-0000-4000-8000-000000000005', null, '+919822300095', :a_branch_parent, :a_manager);
select matches(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000004'), 'open work: a lead at ', 'a lead with their second number counts');
select is(jsonb_array_length(pg_temp.work(:a_owner, 'd7e00000-0000-4000-8000-000000000004') -> 'work'), 1, 'and the page shows it');
update public.customers set mobile = '+919822300095' where id = 'd7e00000-0000-4000-8000-000000000002';
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000004'), 'done', 'not when that number is the mobile of another customer');
update public.customers set mobile = '+919822300002', alternate_phone = '+919822300095' where id = 'd7e00000-0000-4000-8000-000000000002';
select is(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000004'), 'done', 'nor when another customer has it as a second number too');
update public.customers set alternate_phone = null where id = 'd7e00000-0000-4000-8000-000000000002';
update public.leads set status = 'closed_not_interested', closed_reason = 'No longer needed' where id = 'd7e20000-0000-4000-8000-000000000005';

-- A record that was merged into the customer.
select pg_temp.order_for('d7e10000-0000-4000-8000-000000000002', 'd7e00000-0000-4000-8000-000000000001', 'QA-000002');
select lives_ok(format($$update public.customers set status = 'merged', merged_into_customer_id = 'd7e00000-0000-4000-8000-000000000001', mobile = null where id = 'd7e00000-0000-4000-8000-000000000002'$$), 'a merged record');
alter table public.jobs disable trigger user;
update public.jobs set customer_id = 'd7e00000-0000-4000-8000-000000000002' where id = 'd7e10000-0000-4000-8000-000000000002';
alter table public.jobs enable trigger user;
select matches(pg_temp.why(:a_owner, 'd7e00000-0000-4000-8000-000000000001'), 'QA-000002', 'an order on a merged record counts');

-- Who may ask.
select is(pg_temp.try_as(:a_manager, $$select public.customer_open_work('d7e00000-0000-4000-8000-000000000001')$$), '42501', 'a person who may not remove details cannot ask for the list');
select is(pg_temp.try_as(:b_owner, $$select public.customer_open_work('d7e00000-0000-4000-8000-000000000001')$$), 'P0002', 'another company finds no such customer');
select is(pg_temp.remove(:a_manager, 'd7e00000-0000-4000-8000-000000000001'), '42501', 'a person without the right is refused before anything is named');
select ok(not has_function_privilege('anon', 'public.customer_open_work(uuid)', 'execute'), 'nobody without a sign-in');
select ok(not has_function_privilege('authenticated', 'app.customer_open_work(uuid, uuid[], text[])', 'execute'), 'and the inner list is not open to anybody');

-- After the removal no order can be made for that record.
select is(pg_temp.remove(:a_owner, 'd7e00000-0000-4000-8000-000000000004') , 'ok', 'removed for good');
select throws_like($$ select pg_temp.order_for('d7e10000-0000-4000-8000-000000000004', 'd7e00000-0000-4000-8000-000000000004', 'QA-000004') $$,
  'This customer was removed%', 'an order for a removed customer is refused, whichever way it comes');
select pg_temp.lead_for('d7e20000-0000-4000-8000-000000000004', 'd7e00000-0000-4000-8000-000000000004', '+919822300094', :a_branch_parent, :a_manager);
select is((select l.status || coalesce(l.customer_id::text, ' nobody') from public.leads l where l.id = 'd7e20000-0000-4000-8000-000000000004'), 'new nobody', 'a lead that is saved at that moment is kept, and names no removed customer');
select is((select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.status = 'anonymised' and j.completed_at is null and j.cancelled_at is null), 0::bigint, 'no open order belongs to a removed customer');

select * from finish();
rollback;
