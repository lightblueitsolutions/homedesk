-- Jobs actions through the server (coordinator, 22 Nov 2026; same design as PR 5's access_action):
-- the server passes the person's live session and the visitor's verified internet address in ONE
-- server-only call, so the activity log records the real address of every job change.
begin;
\ir _fixtures.psql

select plan(12);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

-- Calls jobs_action as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_session uuid, p_ip text, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.jobs_action(p_session, p_ip::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager;
select set_config('request.jwt.claims', '', true);

select ok(not has_function_privilege('authenticated', 'public.jobs_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the server door themselves');
select ok(has_function_privilege('service_role', 'public.jobs_action(uuid, inet, text, jsonb)', 'execute'),
  'the server can');

select is(pg_temp.door((select reception from s), '198.51.100.23', 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd),
                     'mobile', '9811100071', 'customer_name', 'Door Person', 'order_source', 'phone',
                     'needs_text', 'Door request',
                     'new_address', jsonb_build_object('address_text', '7 Door Road', 'pin_code', '682020')))),
  'ok', 'a first entry through the server door');
select is((select host(l.ip_address) from public.activity_log l
           join public.jobs j on j.id = l.record_id
           join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100071' and l.record_type = 'jobs' limit 1),
  '198.51.100.23', 'the activity log records the visitor''s verified address');
select is((select l.created_by from public.activity_log l
           join public.jobs j on j.id = l.record_id
           join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100071' and l.record_type = 'jobs' limit 1),
  :a_reception::uuid, 'and the person who did it');

select is(pg_temp.door((select reception from s), '198.51.100.23', 'move_job_stage',
  jsonb_build_object('job_id', (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
                                where c.mobile = '+919811100071'),
                     'stage_id', (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'completed'))),
  'pending_lead', 'the database''s rules and plain reasons come through unchanged');

select is(pg_temp.door((select reception from s), '198.51.100.24', 'confirm_pending_lead',
  jsonb_build_object('job_id', (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
                                where c.mobile = '+919811100071'))),
  'ok', 'confirming a lead through the door');
select is((select host(l.ip_address) from public.activity_log l
           join public.jobs j on j.id = l.record_id
           join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100071' and l.record_type = 'jobs' and l.action like '%updated'
           order by l.created_at desc, l.id desc limit 1),
  '198.51.100.24', 'each change records its own address');

select is(pg_temp.door((select manager from s), '198.51.100.25', 'save_job_settings',
  '{"auto_cancel_at": "04:15", "is_completion_assigned_only": true}'),
  'not_allowed', 'only the Owner changes the job rules');
select is(pg_temp.door((select owner from s), '198.51.100.26', 'save_job_settings',
  '{"auto_cancel_at": "04:15", "is_completion_assigned_only": true}'),
  'ok', 'the Owner changes the job rules');
select is((select host(l.ip_address) from public.activity_log l
           where l.record_type = 'tenant_settings' and l.tenant_id = :tenant_a
           order by l.created_at desc, l.id desc limit 1),
  '198.51.100.26', 'with the address in the log');

update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out' where session_id = (select reception from s);
select is(pg_temp.door((select reception from s), '198.51.100.23', 'confirm_pending_lead', '{}'),
  '42501', 'a session that has ended cannot act');

select * from finish();
rollback;
