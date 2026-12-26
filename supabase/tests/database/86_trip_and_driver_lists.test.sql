-- A trip whose orders belong to different workspaces (Phase 1 section 8.1, DL-5421), and the drivers that a
-- manager can allow above the cash limit (DL-5413).
begin;
\ir _fixtures.psql

select no_plan();
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid(); v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.jobs_action(v_session, '198.51.100.86'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || case when v_hint ~ '^[a-z0-9_]+(,[a-z0-9_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v -> 'data' #>> '{}', 'ok');
end;
$$;

-- One trip: a delivery and a lab visit for one customer.
create temp table t (k text primary key, id uuid);
do $$
declare v_customer uuid; v_trip uuid;
begin
  insert into public.customers (tenant_id, name, source) values ('d1000000-0000-4000-8000-000000000000', 'Trip Test', 'phone') returning id into v_customer;
  insert into public.trips (tenant_id, branch_id) values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001') returning id into v_trip;
  with made as (
    insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, is_number_pending, order_source, needs_text,
                             requested_on, stage_id, trip_id, created_by, first_entry_by)
    select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', s.workspace_id,
           case when s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' then 'PD-986001' else 'LS-986001' end, v_customer, true, 'phone', 'Trip',
           app.tenant_today('d1000000-0000-4000-8000-000000000000'), s.id, v_trip,
           'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
    from public.workspace_stages s
    where s.tag = 'new' and s.workspace_id in ('d1a00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000002')
    returning id, job_number)
  insert into t select case when job_number like 'PD%' then 'delivery' else 'visit' end, id from made;
end $$;
create function pg_temp.dispatch(p_k text, p_more jsonb default '{}') returns text language sql as $$
  select pg_temp.door('d1c00000-0000-4000-8000-000000000002', 'set_job_dispatch', jsonb_build_object('job_id', (select id from t where k = p_k),
    'dispatch', jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006',
      'transport_option_id', (select o.id from public.transport_options o where o.tenant_id = 'd1000000-0000-4000-8000-000000000000'
                              and o.is_active and not o.is_external and not o.needs_driver order by o.sort_order limit 1)) || p_more)) $$;
create function pg_temp.crew(p_k text) returns text language sql as $$
  select string_agg(a.assignment_role || case when a.is_lead_worker then ' lead' else '' end, ', ' order by a.assignment_role)
  from public.job_assignments a where a.job_id = (select id from t where k = p_k) and a.removed_at is null $$;
select is((select count(*) from t), 2::bigint, 'a trip of two orders of different workspaces');

-- The lab works in a team with a lead worker; the delivery goes with one person.
update public.workspaces set is_team_allowed = true, is_lead_worker_used = true where id = :ws_ls;
update public.workspaces set is_team_allowed = false, is_lead_worker_used = false where id = :ws_pd;
select is(pg_temp.dispatch('visit', jsonb_build_object('accompanying_staff_ids', jsonb_build_array(:a_verifier), 'lead_worker_id', :a_verifier)), 'ok',
  'the visit goes out with a team and a lead worker');
select is(pg_temp.crew('visit'), 'accompanying lead, assigned', 'who are on the visit');
select is(pg_temp.crew('delivery'), 'assigned', 'the delivery of the same trip goes with the assigned person alone');
select is((select count(distinct transport_option_id) || ' ' || count(transport_option_id) from public.jobs where id in (select id from t)), '1 2',
  'both have the same transport');

-- The other way round: what the opened order does not use is not taken from the other one.
select is(pg_temp.dispatch('delivery'), 'ok', 'the delivery is sent again');
select is(pg_temp.crew('visit'), 'accompanying lead, assigned', 'the visit keeps its team and its lead worker');
update public.staff_branches set is_active = false where staff_id = :a_verifier;
savepoint left_branch;
select is(pg_temp.dispatch('delivery'), 'ok', 'sent again after one of the team stopped working at the branch');
select is(pg_temp.crew('visit'), 'assigned', 'that person is not kept');
rollback to left_branch;
update public.staff_branches set is_active = true where staff_id = :a_verifier;
savepoint blocked;
update public.staff_profiles set status = 'locked' where id = :a_verifier;
select is(pg_temp.dispatch('delivery'), 'ok', 'sent again after the sign-in of one of the team was blocked');
select is(pg_temp.crew('visit'), 'assigned', 'that person is not kept either');
rollback to blocked;
savepoint external_only;
select is(pg_temp.dispatch('delivery', jsonb_build_object('assigned_staff_id', null, 'external_driver_id', 'd1f10000-0000-4000-8000-000000000001',
  'transport_option_id', (select o.id from public.transport_options o where o.tenant_id = :tenant_a and o.is_active and o.is_external order by o.sort_order limit 1))),
  'ok', 'the delivery goes with an external driver alone');
select is(pg_temp.crew('visit'), null, 'nobody is left on the visit');
rollback to external_only;
select is(pg_temp.dispatch('delivery', jsonb_build_object('assigned_staff_id', :a_verifier)), 'ok', 'the delivery is given to the other person of the visit');
select is(pg_temp.crew('visit'), 'assigned lead', 'who is still the lead worker of the visit');
select is(pg_temp.dispatch('visit', jsonb_build_object('lead_worker_id', :a_field1)), 'ok', 'the visit with another lead worker and no team');
select is(pg_temp.crew('visit'), 'assigned lead', 'has that one');
select is(pg_temp.dispatch('delivery', jsonb_build_object('assigned_staff_id', :a_verifier)), 'ok', 'the delivery goes to somebody who was not on the visit');
select is(pg_temp.crew('visit'), 'assigned', 'and the lead worker who left is not kept');

-- Two orders that both take a team and a lead worker: what is chosen counts for both, "no team" too.
update public.workspaces set is_team_allowed = true, is_lead_worker_used = true where id = :ws_pd;
select is(pg_temp.dispatch('delivery', jsonb_build_object('accompanying_staff_ids', jsonb_build_array(:a_verifier), 'lead_worker_id', :a_verifier)), 'ok',
  'a team for both');
select is(pg_temp.crew('visit'), 'accompanying lead, assigned', 'is on both');
select is(pg_temp.dispatch('delivery'), 'ok', 'then no team');
select is(pg_temp.crew('visit'), 'assigned', 'is no team on both');
update public.workspaces set is_team_allowed = false, is_lead_worker_used = false where id = :ws_pd;

-- The rules of the opened order still hold.
select is(pg_temp.dispatch('delivery', jsonb_build_object('accompanying_staff_ids', jsonb_build_array(:a_verifier))), 'error team_not_allowed',
  'a team is refused where the opened order takes none');
select is(pg_temp.dispatch('delivery', jsonb_build_object('lead_worker_id', :a_field1)), 'error lead_invalid', 'and so is a lead worker');
select is(pg_temp.dispatch('visit', jsonb_build_object('lead_worker_id', :a_verifier)), 'error lead_invalid', 'a lead worker must be on the order');
select is(pg_temp.dispatch('visit'), 'ok', 'no lead worker has to be chosen');
select is(pg_temp.crew('visit'), 'assigned', 'and then there is none');

-- "Allow above the cash limit" offers the drivers that dispatch offers: also one with no branch of their own.
create function pg_temp.has_driver() returns boolean language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002');
  perform set_config('role', 'authenticated', true);
  v := public.money_job_panel((select id from pg_temp.t where k = 'delivery'));
  perform set_config('role', 'none', true);
  return exists (select 1 from jsonb_array_elements(v -> 'driver_limit' -> 'drivers') x where x ->> 'id' = 'd1f10000-0000-4000-8000-000000000001');
end $$;
grant select on t to authenticated;
delete from public.external_driver_branches where driver_id = 'd1f10000-0000-4000-8000-000000000001';
select is(pg_temp.has_driver(), true, 'a driver with no branch of their own can be allowed');
insert into public.external_driver_branches (tenant_id, driver_id, branch_id) values (:tenant_a, 'd1f10000-0000-4000-8000-000000000001', :a_branch_child);
select is(pg_temp.has_driver(), false, 'a driver of another branch alone cannot');
insert into public.external_driver_branches (tenant_id, driver_id, branch_id) values (:tenant_a, 'd1f10000-0000-4000-8000-000000000001', :a_branch_parent);
select is(pg_temp.has_driver(), true, 'a driver of this branch can');
update public.external_driver_branches set is_enabled = false where driver_id = 'd1f10000-0000-4000-8000-000000000001' and branch_id = :a_branch_parent;
select is(pg_temp.has_driver(), false, 'one who is switched off here cannot, as at dispatch');
update public.jobs set external_driver_id = 'd1f10000-0000-4000-8000-000000000001' where id = (select id from t where k = 'delivery');
select is(pg_temp.has_driver(), true, 'unless the order is already with them');

select * from finish();
rollback;
