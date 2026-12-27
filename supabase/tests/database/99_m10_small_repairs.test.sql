-- Small repairs of M10: who is told when a trip is dispatched again (DL-6414), and the files of an order for
-- somebody who sees the order but not the customers (DL-6415).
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
    v := public.jobs_action(v_session, '198.51.100.87'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || case when v_hint ~ '^[a-z0-9_]+(,[a-z0-9_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return coalesce(v -> 'data' #>> '{}', 'ok');
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- One trip: a delivery and a lab visit for one customer. Both go out with a team.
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
           case when s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' then 'PD-987001' else 'LS-987001' end, v_customer, true, 'phone', 'Trip',
           app.tenant_today('d1000000-0000-4000-8000-000000000000'), s.id, v_trip,
           'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
    from public.workspace_stages s
    where s.tag = 'new' and s.workspace_id in ('d1a00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000002')
    returning id, job_number)
  insert into t select case when job_number like 'PD%' then 'delivery' else 'visit' end, id from made;
end $$;
update public.workspaces set is_team_allowed = true, is_lead_worker_used = false where id in (:ws_pd, :ws_ls);
create function pg_temp.dispatch(p_k text, p_more jsonb default '{}') returns text language sql as $$
  select pg_temp.door('d1c00000-0000-4000-8000-000000000002', 'set_job_dispatch', jsonb_build_object('job_id', (select id from t where k = p_k),
    'dispatch', jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006',
      'transport_option_id', (select o.id from public.transport_options o where o.tenant_id = 'd1000000-0000-4000-8000-000000000000'
                              and o.is_active and not o.is_external and not o.needs_driver order by o.sort_order limit 1)) || p_more)) $$;
-- Who has been told, as "person:order" with the number of times.
create function pg_temp.told(p_staff uuid) returns text language sql as $$
  select coalesce(string_agg(t.k || ' ' || (select count(*) from public.notifications n where n.recipient_staff_id = p_staff and n.event_key = 'jobs.job_assigned'
                                            and n.record_id = t.id), ', ' order by t.k), '') from t $$;

-- ================================================================ who is told (DL-6414)
select is(pg_temp.dispatch('delivery'), 'ok', 'the trip goes out with one person');
select is(pg_temp.told(:a_field1), 'delivery 1, visit 1', 'who is told once for each order');
select is(pg_temp.dispatch('delivery'), 'ok', 'the same dispatch is saved again');
select is(pg_temp.told(:a_field1), 'delivery 1, visit 1', 'and nobody is told a second time');
select is(pg_temp.dispatch('visit', jsonb_build_object('accompanying_staff_ids', jsonb_build_array(:a_verifier))), 'ok', 'then a second person joins');
select is(pg_temp.told(:a_verifier), 'delivery 1, visit 1', 'the new person is told');
select is(pg_temp.told(:a_field1), 'delivery 1, visit 1', 'the first one, for whom nothing changed, is not');
select is(pg_temp.dispatch('visit', jsonb_build_object('assigned_staff_id', :a_verifier, 'accompanying_staff_ids', jsonb_build_array(:a_field1))), 'ok',
  'the two change places');
select is(pg_temp.told(:a_verifier) || ' / ' || pg_temp.told(:a_field1), 'delivery 2, visit 2 / delivery 2, visit 2', 'both are told: their part changed');
select is(pg_temp.dispatch('visit', jsonb_build_object('assigned_staff_id', :a_verifier)), 'ok', 'the first person leaves the trip');
select is(pg_temp.dispatch('visit'), 'ok', 'and takes it over alone later');
select is(pg_temp.told(:a_field1), 'delivery 3, visit 3', 'who comes back is told again');

-- ================================================================ the files of an order (DL-6415)
insert into public.attachments (id, tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
select ('d1aa0000-0000-4000-8000-00000000000' || n)::uuid, j.tenant_id, j.customer_id, j.id, purpose,
       j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/' || n || '.jpg', n || '.jpg', 'image/jpeg', 1000, :a_reception
from public.jobs j, (values (1, 'job_photo'), (2, 'verification_photo'), (3, 'job_photo'), (4, 'invoice_photo')) f(n, purpose)
where j.id = (select id from t where k = 'visit');
update public.attachments set deleted_at = now(), deleted_by = :a_reception, delete_reason = 'Test' where id = 'd1aa0000-0000-4000-8000-000000000003';
create function pg_temp.files(p_user uuid) returns text language sql as $$
  select pg_temp.read_as(p_user, format($q$select string_agg(f ->> 'file_name', ',' order by f ->> 'file_name')
                                           from jsonb_array_elements(public.job_sheet(%L) -> 'files') f$q$, (select id from t where k = 'visit'))) $$;
select is(pg_temp.files(:a_reception), '1.jpg,2.jpg', 'somebody who sees orders and customers sees the files of the order, each once');
update public.role_permissions rp set is_granted = false
where rp.permission_key = 'customers.view' and rp.role_id = (select role_id from public.staff_profiles where id = :a_reception);
select is(pg_temp.read_as(:a_reception, 'select app.has_permission(''customers.view'')::text'), 'false', 'the role then loses the customers');
select is(pg_temp.read_as(:a_reception, format('select (public.job_sheet(%L) is not null)::text', (select id from t where k = 'visit'))), 'true', 'it still sees the order');
select is(pg_temp.files(:a_reception), '1.jpg,2.jpg', 'and the same files, which it could open and add before as well');
select is(pg_temp.read_as(:a_reception, format('select count(*)::text from public.attachments where job_id = %L', (select id from t where k = 'visit'))), '0',
  'the files themselves stay closed outside the order');
select is(pg_temp.read_as(:a_reception, format('select count(*)::text from app.job_files(%L) where purpose = ''invoice_photo''', (select id from t where k = 'visit'))), '0',
  'a photo of the bill keeps its own rule and is not among them');
select is(pg_temp.files(:b_owner), null, 'another company gets nothing');
select is(pg_temp.read_as(:b_owner, format('select count(*)::text from app.job_files(%L)', (select id from t where k = 'visit'))), '0', 'also when it asks for the files directly');
select ok(not has_function_privilege('anon', 'app.job_files(uuid)', 'execute'), 'and nobody who is not signed in can ask');

select * from finish();
rollback;
