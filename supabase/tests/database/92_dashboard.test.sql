-- Dashboard (Ibrahim's request of 23 Nov 2026, DL-350 to DL-356): who sees which branches, the
-- branch comparison rule, the same recorded sales as the Today board, no customer details, the
-- Owner-only access screen and its server door, and the two-tenant checks. Speed is 93.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_b '''e2a00000-0000-4000-8000-000000000001'''
\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set b_customer '''e2d00000-0000-4000-8000-000000000001'''
\set today 'app.tenant_today(''d1000000-0000-4000-8000-000000000000'')'
\set a_viewer '''d1c00000-0000-4000-8000-0000000000a1'''
\set a_viewer2 '''d1c00000-0000-4000-8000-0000000000a2'''

create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.dash(p_user uuid, p_day date default null, p_branch uuid default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.dashboard_day(%L, %L)', p_day, p_branch)) $$;

-- Calls dashboard_action as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform public.dashboard_action(v_session, '198.51.100.40'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
-- One group (type label) of a dashboard.
create function pg_temp.grp(p_dash jsonb, p_label text) returns jsonb
language sql as $$ select g from jsonb_array_elements(p_dash -> 'groups') g where g ->> 'type_label' = p_label $$;
create function pg_temp.ws_row(p_group jsonb, p_ws uuid) returns jsonb
language sql as $$ select w from jsonb_array_elements(p_group -> 'workspaces') w where (w ->> 'id')::uuid = p_ws $$;
create function pg_temp.br_row(p_group jsonb, p_branch uuid) returns jsonb
language sql as $$ select b from jsonb_array_elements(p_group -> 'branches') b where (b ->> 'id')::uuid = p_branch $$;

-- The figures before this file adds its jobs, so checks are made on what the new jobs add.
create temp table before as
select pg_temp.dash(:a_owner, null, :a_branch_parent) as parent_today,
       pg_temp.dash(:a_owner, (:today - 1), :a_branch_parent) as parent_yesterday,
       pg_temp.dash(:a_owner, null, :a_branch_child) as child_today;
create function pg_temp.added(p_now jsonb, p_before jsonb, p_label text, p_ws uuid, p_key text) returns numeric
language sql as $$
  select coalesce((pg_temp.ws_row(pg_temp.grp(p_now, p_label), p_ws) ->> p_key)::numeric, 0)
       - coalesce((pg_temp.ws_row(pg_temp.grp(p_before, p_label), p_ws) ->> p_key)::numeric, 0) $$;

-- ======================================================================== the day's jobs
-- Clinic (parent): today two orders entered (one completed with 500 - 50 correction, one open),
-- one cancelled today, one pending lead (not an order), one auto-cancelled lead (not an order),
-- yesterday one job completed with 300. Collection centre (child): one completed today with 120.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         requested_window, needs_text, stage_id, stage_changed_at, completed_at, completed_by,
                         cancelled_at, cancelled_by, cancel_reason, is_pending_lead, first_entry_by, created_by, created_at)
values
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920001', :a_customer, 'phone', :today, '10 to 12', 'Dash completed',
   pg_temp.stage(:ws_pd, 'completed'), now(), now(), :a_owner, null, null, null, false, :a_reception, :a_reception, now()),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920002', :a_customer, 'phone', :today, null, 'Dash open',
   pg_temp.stage(:ws_pd, 'new'), now(), null, null, null, null, null, false, :a_reception, :a_reception, now()),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920003', :a_customer, 'phone', :today, null, 'Dash cancelled',
   pg_temp.stage(:ws_pd, 'cancelled'), now(), null, null, now(), :a_manager, 'customer_cancelled', false,
   :a_reception, :a_reception, now()),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920004', :a_customer, 'phone', :today, null, 'Dash pending lead',
   null, now(), null, null, null, null, null, true, :a_reception, :a_reception, now()),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920005', :a_customer, 'phone', :today, null, 'Dash lead auto-cancelled',
   pg_temp.stage(:ws_pd, 'cancelled'), now(), null, null, now(), null, 'pending_not_confirmed', false,
   :a_reception, :a_reception, now()),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920006', :a_customer, 'phone', :today - 1, null, 'Dash yesterday',
   pg_temp.stage(:ws_pd, 'completed'), now() - interval '1 day', now() - interval '1 day', :a_owner, null, null, null,
   false, :a_reception, :a_reception, now() - interval '1 day'),
  (:tenant_a, :a_branch_child, :ws_ls, 'LS-920007', :a_customer, 'phone', :today, null, 'Dash child completed',
   pg_temp.stage(:ws_ls, 'completed'), now(), now(), :a_owner, null, null, null, false, :a_reception, :a_reception, now());

insert into public.invoice_rows (id, tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by)
values ('d1fa0000-0000-4000-8000-0000000000d1', :tenant_a, :a_branch_parent, pg_temp.job('PD-920001'), pg_temp.job('PD-920001'),
        'invoice', 'INV-D1', 500, :today, gen_random_uuid(), :a_reception),
       ('d1fa0000-0000-4000-8000-0000000000d2', :tenant_a, :a_branch_parent, pg_temp.job('PD-920006'), pg_temp.job('PD-920006'),
        'invoice', 'INV-D2', 300, :today - 1, gen_random_uuid(), :a_reception),
       ('d1fa0000-0000-4000-8000-0000000000d3', :tenant_a, :a_branch_child, pg_temp.job('LS-920007'), pg_temp.job('LS-920007'),
        'invoice', 'INV-D3', 120, :today, gen_random_uuid(), :a_reception);
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                 business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('PD-920001'), pg_temp.job('PD-920001'), 'correction', -50,
        'd1fa0000-0000-4000-8000-0000000000d1', 'Discount given', :today, gen_random_uuid(), :a_cashier);

-- A lead rejected by staff while still a lead (review of PR 33, S2): not an order, not a cancellation.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, cancelled_at, cancelled_by, cancel_reason, is_pending_lead,
                         first_entry_by, created_by, created_at)
values (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920008', :a_customer, 'phone', :today, 'Dash lead rejected by staff',
        pg_temp.stage(:ws_pd, 'cancelled'), now(), now(), :a_reception, 'customer_cancelled', false,
        :a_reception, :a_reception, now());
insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by)
values (:tenant_a, pg_temp.job('PD-920008'), :a_branch_parent, 'cancelled', null, pg_temp.stage(:ws_pd, 'cancelled'),
        'customer_cancelled', :a_reception);

-- The other company: one job completed today with a bill of 8,888.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, completed_at, completed_by, first_entry_by, created_by)
values (:tenant_b, :b_branch, :ws_b, 'TD-920001', :b_customer, 'phone', app.tenant_today(:tenant_b), 'B completed',
        pg_temp.stage(:ws_b, 'completed'), now(), :b_owner, :b_owner, :b_owner);
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by)
values (:tenant_b, :b_branch, pg_temp.job('TD-920001'), pg_temp.job('TD-920001'), 'invoice', 'INV-B9', 8888,
        app.tenant_today(:tenant_b), gen_random_uuid(), :b_owner);

-- ======================================================================== figures of one branch
create temp table d as
select pg_temp.dash(:a_owner, null, :a_branch_parent) as parent_today,
       pg_temp.dash(:a_owner, (:today - 1), :a_branch_parent) as parent_yesterday,
       pg_temp.dash(:a_owner, null, :a_branch_child) as child_today;

select is(pg_temp.added((select parent_today from d), (select parent_today from before), 'Clinic', :ws_pd, 'orders'), 3::numeric,
  'orders: jobs entered today, without the pending lead, the auto-cancelled lead and the lead staff rejected');
select is(pg_temp.added((select parent_today from d), (select parent_today from before), 'Clinic', :ws_pd, 'completed'), 1::numeric,
  'completed today');
select is(pg_temp.added((select parent_today from d), (select parent_today from before), 'Clinic', :ws_pd, 'cancelled'), 1::numeric,
  'cancelled today, without the auto-cancelled lead or the rejected lead');
select is(pg_temp.added((select parent_today from d), (select parent_today from before), 'Clinic', :ws_pd, 'sales'), 450::numeric,
  'recorded sales: the invoice and its correction (500 - 50)');
select is(pg_temp.added((select parent_today from d), (select parent_today from before), 'Clinic', :ws_pd, 'prev_sales'), 300::numeric,
  'the day before for comparison: yesterday''s 300');
select is(pg_temp.added((select parent_yesterday from d), (select parent_yesterday from before), 'Clinic', :ws_pd, 'sales'), 300::numeric,
  'choosing yesterday shows yesterday''s sales');
select is((select parent_yesterday from d) ->> 'day', (:today - 1)::text, 'the chosen day is returned');
select is((select parent_today from d) ->> 'branch_id', :a_branch_parent::text, 'one branch view');
select ok(jsonb_array_length((select parent_today from d) -> 'groups') = 1, 'one branch: one group');
select is(pg_temp.dash(:a_owner, :today + 5, :a_branch_parent) ->> 'day', (:today)::text, 'a future day shows today');

-- Same figure as the Today board (DL-351).
select is((pg_temp.read_as(:a_owner, format('select public.today_board(%L)', :a_branch_parent)) -> 'sales' ->> 'total')::numeric,
          (select sum((w ->> 'sales')::numeric) from jsonb_array_elements(pg_temp.grp((select parent_today from d), 'Clinic') -> 'workspaces') w),
  'today''s recorded sales equal the Today board''s total for the same branch');

-- Services of the day: job number, workspace, stage, window and sales; no customer details.
select ok(exists (select 1 from jsonb_array_elements((select parent_today from d) -> 'services') s
                  where s ->> 'job_number' = 'PD-920001' and (s ->> 'sales')::numeric = 450 and s ->> 'status' = 'completed'
                    and s ->> 'requested_window' = '10 to 12'),
  'the completed service with its sales');
select ok(exists (select 1 from jsonb_array_elements((select parent_today from d) -> 'services') s
                  where s ->> 'job_number' = 'PD-920003' and s ->> 'status' = 'cancelled'), 'the cancelled one, marked');
select ok(not exists (select 1 from jsonb_array_elements((select parent_today from d) -> 'services') s
                      where s ->> 'job_number' in ('PD-920004', 'PD-920005', 'PD-920008')), 'leads are not services');
select ok(not exists (select 1 from jsonb_array_elements((select parent_today from d) -> 'services') s
                      where s ?| array['customer_name', 'customer_id', 'mobile', 'address', 'needs_text']),
  'no customer name, mobile, address or notes on the dashboard');
select is((select parent_today from d) ->> 'services_truncated', 'false', 'not cut');

-- ======================================================================== all locations
create temp table al as select pg_temp.dash(:a_owner) as owner_all;
select ok((select owner_all from al) ->> 'branch_id' is null and ((select owner_all from al) ->> 'can_compare')::boolean,
  'the Owner gets all locations');
select is(jsonb_array_length((select owner_all from al) -> 'groups'), 2,
  'branches of different type labels are never added up together (Clinic and Collection centre)');
select ok(pg_temp.br_row(pg_temp.grp((select owner_all from al), 'Clinic'), :a_branch_parent) is not null
      and pg_temp.br_row(pg_temp.grp((select owner_all from al), 'Clinic'), :a_branch_child) is null,
  'each branch only in its own group');
select is((pg_temp.grp((select owner_all from al), 'Collection centre') -> 'totals' ->> 'sales')::numeric
          - coalesce((pg_temp.grp((select child_today from before), 'Collection centre') -> 'totals' ->> 'sales')::numeric, 0),
          120::numeric, 'the collection centre''s total');
select is((pg_temp.br_row(pg_temp.grp((select owner_all from al), 'Clinic'), :a_branch_parent) ->> 'sales')::numeric,
          (pg_temp.grp((select parent_today from d), 'Clinic') -> 'totals' ->> 'sales')::numeric,
  'a branch row equals that branch''s own view');
select ok(not ((select owner_all from al) ? 'services'), 'no services list in the all-locations view');

-- ======================================================================== who sees what
-- Branch manager: manages the clinic and its child centre; no comparison without the key.
select ok(pg_temp.dash(:a_manager, null, :a_branch_child) is not null, 'a branch manager sees a managed branch');
select ok(not (pg_temp.dash(:a_manager) ->> 'can_compare')::boolean
          and pg_temp.dash(:a_manager) ->> 'branch_id' is not null,
  'a branch manager without "Compare all locations" gets one branch, not all locations');
select is(jsonb_array_length(pg_temp.dash(:a_manager) -> 'groups'), 1, 'and only that branch''s figures');
-- The Owner allows the manager to see branch comparisons on the branch screen (review of PR 33, S1).
update public.branch_managers set may_see_comparisons = true where tenant_id = :tenant_a and staff_id = :a_manager;
select ok((pg_temp.dash(:a_manager) ->> 'can_compare')::boolean and pg_temp.dash(:a_manager) ->> 'branch_id' is null,
  'a manager allowed to see comparisons gets all locations');
select is((select array_agg((b ->> 'id')::uuid order by b ->> 'name') from jsonb_array_elements(pg_temp.dash(:a_manager) -> 'branches') b),
          array[:a_branch_parent::uuid, :a_branch_child::uuid], 'only the branches they manage and their child branch');
update public.branch_managers set may_see_comparisons = false where tenant_id = :tenant_a and staff_id = :a_manager;
select ok(not (pg_temp.dash(:a_manager) ->> 'can_compare')::boolean, 'switched off again: one branch at a time');
-- Operational staff without the key see nothing.
select is(pg_temp.dash(:a_reception), null, 'a receptionist has no dashboard');
select is(pg_temp.dash(:a_cashier), null, 'a cashier has no dashboard');
select is(pg_temp.dash(:a_field1), null, 'field staff have no dashboard');
select set_config('request.jwt.claims', '', true);
set local role authenticated;
select is(public.dashboard_day(), null, 'nobody signed in: nothing');
reset role;

-- ======================================================================== the Owner's access screen
select ok(pg_temp.read_as(:a_owner, 'select public.dashboard_access()') is not null, 'the Owner reads dashboard access');
select is(pg_temp.read_as(:a_manager, 'select public.dashboard_access()'), null, 'a branch manager does not');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.dashboard_access()') -> 'roles') r,
                      unnest(array['view_dashboard', 'compare_branches', 'all_branches', 'is_view_only']) k
                 where jsonb_typeof(r -> k) <> 'boolean'),
          'every role''s dashboard switches are true or false, never empty (a switch needs an on or off state)');
select ok(not has_function_privilege('authenticated', 'public.dashboard_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the dashboard door themselves');
select ok(has_function_privilege('service_role', 'public.dashboard_action(uuid, inet, text, jsonb)', 'execute'), 'the server can');
select ok(not has_function_privilege('authenticated', 'app.dashboard_figures(uuid, uuid[], timestamptz, timestamptz)', 'execute'),
  'the figures helper is not callable by users');

select is(pg_temp.door(:a_manager, 'create_viewer_role', '{"name": "Manager made"}'), 'not_allowed',
  'only the Owner creates a dashboard role');
select is(pg_temp.door(:a_owner, 'create_viewer_role', '{"name": "Branch Manager"}'), 'name_taken', 'names are unique');
select is(pg_temp.door(:a_owner, 'create_viewer_role', '{"name": " "}'), 'name_invalid', 'a name is needed');
select is(pg_temp.door(:a_owner, 'create_viewer_role', '{"name": "Senior viewer", "compare": true, "all_branches": true}'), 'ok',
  'the Owner creates a view-only dashboard role');
select is(pg_temp.door(:a_owner, 'create_viewer_role', '{"name": "Centre viewer"}'), 'ok', 'and one for a single branch');
select is((select host(l.ip_address) from public.activity_log l
           join public.roles r on r.id = l.record_id
           where r.name = 'Senior viewer' and l.record_type = 'roles' limit 1),
  '198.51.100.40', 'the activity log records the visitor''s verified address');
select is((select array_agg(rp.permission_key order by rp.permission_key) from public.role_permissions rp
           join public.roles r on r.id = rp.role_id where r.name = 'Senior viewer' and rp.is_granted),
          array['access.all_branches', 'insights.compare_branches', 'insights.view_dashboard'],
  'the view-only role has the dashboard keys and nothing else');
select is((select array_agg(rp.permission_key) from public.role_permissions rp
           join public.roles r on r.id = rp.role_id where r.name = 'Centre viewer' and rp.is_granted),
          array['insights.view_dashboard'], 'the single-branch role has only "View dashboard"');

-- Two people in those roles: one over all locations, one at the collection centre only.
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
values (:a_viewer, :tenant_a, 'Senior Viewer', 'demo.viewer', '9000000091',
        (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer')),
       (:a_viewer2, :tenant_a, 'Centre Viewer', 'demo.viewer2', '9000000092',
        (select id from public.roles where tenant_id = :tenant_a and name = 'Centre viewer'));
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_viewer2, :a_branch_child);
insert into auth.users (id, email) values (:a_viewer, 'viewer@test.invalid'), (:a_viewer2, 'viewer2@test.invalid');
update public.staff_profiles set user_id = id where id in (:a_viewer, :a_viewer2);

select is((pg_temp.dash(:a_viewer) -> 'groups'), (select owner_all from al) -> 'groups',
  'the senior viewer sees the same all-locations figures as the Owner');
select ok(pg_temp.dash(:a_viewer, null, :a_branch_parent) -> 'services' is not null, 'and each branch''s services');
select is(pg_temp.dash(:a_viewer2, null, :a_branch_parent), null, 'the centre viewer cannot open the clinic');
select is(pg_temp.dash(:a_viewer2) ->> 'branch_id', :a_branch_child::text, 'the centre viewer lands on their centre');
select ok(not (pg_temp.dash(:a_viewer2) ->> 'can_compare')::boolean, 'one branch: no comparison');
select is(jsonb_array_length(pg_temp.dash(:a_viewer2) -> 'branches'), 1, 'and only their branch in the list');

-- View only: the senior viewer reads no job, customer, invoice row or payment directly.
select is(pg_temp.read_as(:a_viewer, 'select to_jsonb(count(*)) from public.jobs'), '0'::jsonb, 'the viewer reads no jobs');
select is(pg_temp.read_as(:a_viewer, 'select to_jsonb(count(*)) from public.customers'), '0'::jsonb, 'no customers');
select is(pg_temp.read_as(:a_viewer, 'select to_jsonb(count(*)) from public.invoice_rows'), '0'::jsonb, 'no invoice rows');
select is(pg_temp.read_as(:a_viewer, 'select to_jsonb(count(*)) from public.payments'), '0'::jsonb, 'no payments');

-- Switching keys on a custom role.
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'insights.compare_branches', 'on', false)), 'ok', 'the Owner switches comparison off');
select ok(pg_temp.dash(:a_viewer) ->> 'branch_id' is not null, 'the viewer then gets one branch, not all locations');
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'insights.view_dashboard', 'on', false)), 'ok', 'and the dashboard off');
select is(pg_temp.dash(:a_viewer), null, 'the viewer then sees nothing');
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'insights.view_dashboard', 'on', true)), 'ok', 'switched back on');
select ok(pg_temp.dash(:a_viewer) is not null, 'the viewer sees it again');
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist'),
          'key', 'insights.view_dashboard', 'on', true)), 'built_in_role', 'built-in roles are fixed');
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'money.close_day', 'on', true)), 'value_invalid', 'only dashboard keys can be switched here');
select is(pg_temp.door(:a_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'insights.view_dashboard', 'on', 'yes')), 'value_invalid', 'on or off must be a toggle value');
select is(pg_temp.door(:a_owner, 'set_role_key', '{"role_id": "not-an-id", "key": "insights.view_dashboard", "on": true}'),
  'value_invalid', 'a malformed id is refused');
select is(pg_temp.door(:a_owner, 'nope', '{}'), 'value_invalid', 'unknown actions are refused');

-- ======================================================================== two companies
select is(pg_temp.dash(:b_owner, null, :a_branch_parent), null, 'company B cannot open company A''s branch');
select is(pg_temp.dash(:a_owner, null, :b_branch), null, 'nor A company B''s');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.dash(:a_owner) -> 'groups') g,
                                    jsonb_array_elements(g -> 'branches') b where (b ->> 'id')::uuid = :b_branch),
  'company A''s all-locations view has no company B branch');
select is((pg_temp.grp(pg_temp.dash(:b_owner), 'Branch') -> 'totals' ->> 'sales')::numeric >= 8888, true,
  'company B sees its own sales');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.dash(:b_owner, null, :b_branch) -> 'services') s
                      where s ->> 'job_number' like 'PD-%' or s ->> 'job_number' like 'LS-%'),
  'and none of company A''s services');
select is(pg_temp.door(:b_owner, 'set_role_key', jsonb_build_object('role_id',
          (select id from public.roles where tenant_id = :tenant_a and name = 'Senior viewer'),
          'key', 'insights.view_dashboard', 'on', false)), 'not_found', 'company B''s Owner cannot change company A''s role');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.read_as(:b_owner, 'select public.dashboard_access()') -> 'roles') r
                      where r ->> 'name' in ('Senior viewer', 'Centre viewer', 'Delivery driver')),
  'nor see its roles');

select * from finish();
rollback;
