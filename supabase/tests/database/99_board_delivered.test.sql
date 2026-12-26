-- Workspace board: the Delivered column the Owner can switch off, and the facts on every card
-- (decisions DL-1950 to DL-1957, cards TC-P3M42-01 and 02). Checks: the switch is the Owner's alone and
-- is logged; off hides the column only (no order is touched); the board keeps its old shape for open
-- work; delivered orders are today's only; the assigned person and delay clock are on each card; the
-- other company sees and changes nothing.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set a_address '''d1d10000-0000-4000-8000-000000000001'''
\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set b_customer '''e2d00000-0000-4000-8000-000000000001'''
\set ws_b '''e2a00000-0000-4000-8000-000000000001'''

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

-- A statement as a signed-in user: 'ok', or the error code.
create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.board(p_user uuid, p_ws uuid) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.workspace_board(%L)', p_ws)) $$;
-- Job numbers in one list of a board.
create function pg_temp.numbers(p_board jsonb, p_key text) returns text[]
language sql as $$
  select coalesce(array_agg(j ->> 'job_number' order by j ->> 'job_number'), '{}')
  from jsonb_array_elements(p_board -> p_key) j
$$;

-- (The two open orders are booked for yesterday so the delay clock never depends on how close to local midnight the test runs.)
-- (Delivered today: 5 minutes ago, but never before local midnight, or it is yesterday's.)
-- Jobs: one waiting in New for 50 minutes (limit 30), one out for delivery, one delivered today, one
-- delivered 3 days ago. The other company has one delivered today.
update public.delay_alert_settings set dispatch_within_minutes = 30, complete_within_minutes = 60
where workspace_id = :ws_pd;
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, stage_changed_at, started_at, dispatched_at, driver_staff_id,
                         completed_at, completed_by, is_deferred, is_number_pending, first_entry_by, created_by, created_at)
values
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920001', :a_customer, :a_address, 'phone', app.tenant_today(:tenant_a) - 1, 'Waiting',
   pg_temp.stage(:ws_pd, 'new'), now() - interval '50 minutes', null, null, null, null, null, false, false,
   :a_reception, :a_reception, now() - interval '55 minutes'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920002', :a_customer, :a_address, 'phone', app.tenant_today(:tenant_a) - 1, 'Out now',
   pg_temp.stage(:ws_pd, 'in_progress'), now() - interval '90 minutes', now() - interval '90 minutes', now() - interval '90 minutes', :a_field1,
   null, null, false, false, :a_reception, :a_reception, now() - interval '2 hours'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920003', :a_customer, :a_address, 'phone', app.tenant_today(:tenant_a), 'Delivered today',
   pg_temp.stage(:ws_pd, 'completed'), now() - interval '5 minutes', null, null, null,
   greatest(now() - interval '5 minutes', app.tenant_today(:tenant_a)::timestamp at time zone 'Asia/Kolkata'), :a_owner,
   false, false, :a_reception, :a_reception, now() - interval '3 hours'),
  (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920004', :a_customer, :a_address, 'phone', app.tenant_today(:tenant_a) - 3, 'Delivered days ago',
   pg_temp.stage(:ws_pd, 'completed'), now() - interval '3 days', null, null, null, now() - interval '3 days', :a_owner,
   false, false, :a_reception, :a_reception, now() - interval '3 days 2 hours');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, pg_temp.job('PD-920002'), :a_field1, 'assigned', :a_manager);
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, completed_at, completed_by, first_entry_by, created_by)
values (:tenant_b, :b_branch, :ws_b, 'TD-920001', :b_customer, 'phone', app.tenant_today(:tenant_b), 'Other company done',
        pg_temp.stage(:ws_b, 'completed'), now(), :b_owner, :b_owner, :b_owner);

-- ---------------------------------------------------------------- the switch
select is((select is_delivered_column_on from public.workspaces where id = :ws_pd), true,
  'the Delivered column is on for every workspace to begin with');
select is(pg_temp.try_as(:a_manager, format('select public.set_workspace_delivered_column(%L, false)', :ws_pd)), '42501',
  'a manager cannot switch it');
select is(pg_temp.try_as(:a_reception, format('select public.set_workspace_delivered_column(%L, false)', :ws_pd)), '42501',
  'a receptionist cannot switch it');
select is(pg_temp.try_as(:b_owner, format('select public.set_workspace_delivered_column(%L, false)', :ws_pd)), '42501',
  'the other company''s Owner cannot switch this company''s workspace');
select is((select is_delivered_column_on from public.workspaces where id = :ws_pd), true,
  'none of those refusals changed anything');
select is(pg_temp.try_as(:a_owner, format('select public.set_workspace_delivered_column(%L, null)', :ws_pd)), '22023',
  'the answer must be on or off');
select is(pg_temp.try_as(:a_owner, format('select public.set_workspace_delivered_column(%L, true)', gen_random_uuid())), '42501',
  'an unknown workspace is refused');
select ok(not has_function_privilege('anon', 'public.set_workspace_delivered_column(uuid, boolean)', 'execute'),
  'nobody signed out can call the switch');

-- A direct update, even by someone allowed to manage settings, cannot change the switch (review B2).
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, sp.role_id, 'access.manage_settings', 'full'
from public.staff_profiles sp where sp.id = :a_reception
on conflict do nothing;
select is(pg_temp.try_as(:a_reception, format('update public.workspaces set is_delivered_column_on = false where id = %L', :ws_pd)), '42501',
  'even with Manage settings, a direct update of the switch is refused');
select is((select is_delivered_column_on from public.workspaces where id = :ws_pd), true, 'and the switch is unchanged');

-- ---------------------------------------------------------------- the board while the column is on
select is(pg_temp.numbers(pg_temp.board(:a_reception, :ws_pd), 'delivered_jobs'), array['PD-920003'],
  'the Delivered column holds today''s delivered orders, not older ones');
select ok('PD-920003' <> all (pg_temp.numbers(pg_temp.board(:a_reception, :ws_pd), 'jobs')),
  'open work (jobs) never holds a delivered order, as before');
select ok(pg_temp.numbers(pg_temp.board(:a_reception, :ws_pd), 'jobs') @> array['PD-920001', 'PD-920002'],
  'open work still lists the open orders');
select ok((pg_temp.board(:a_reception, :ws_pd) -> 'stages')::text not like '%completed%',
  'stages still never list Completed (the board keeps its old shape)');
select is(jsonb_array_length(pg_temp.board(:a_reception, :ws_pd) -> 'delivered'), 1,
  'the Delivered column''s own stage is listed under delivered');
select is((pg_temp.board(:a_reception, :ws_pd) ->> 'is_delivered_column_on')::boolean, true, 'the board says the column is on');
select is((pg_temp.board(:a_reception, :ws_pd) ->> 'me_staff_id')::uuid, :a_reception, 'the board says who is looking');

-- Who it is assigned to, and the delay clock.
select is((select j ->> 'assigned_staff_id' from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920002'), :a_field1::text, 'each card carries the person it is assigned to');
select is((select (j ->> 'delay_limit_minutes')::int from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920001'), 30, 'an order waiting to go out counts against the dispatch limit');
select is((select (j ->> 'delay_limit_minutes')::int from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920002'), 60, 'an order that is out counts against the completion limit');
select ok((select (j ->> 'delay_started_at')::timestamptz from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920001') < now() - interval '45 minutes',
  'the waiting order''s clock started when it entered its stage');
select is((select j -> 'delay_limit_minutes' from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'delivered_jobs') j
           where j ->> 'job_number' = 'PD-920003'), 'null'::jsonb, 'a delivered order has no delay clock');

-- An order booked for a later day is not late yet (review B3).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, stage_changed_at, is_deferred, is_number_pending, first_entry_by, created_by, created_at)
values (:tenant_a, :a_branch_parent, :ws_pd, 'PD-920005', :a_customer, :a_address, 'phone', app.tenant_today(:tenant_a) + 5, 'Booked ahead',
        pg_temp.stage(:ws_pd, 'new'), now() - interval '50 minutes', false, false, :a_reception, :a_reception, now() - interval '55 minutes');
select is((select j -> 'delay_started_at' from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920005'), 'null'::jsonb, 'an order booked for a later day has no delay clock yet');
select is((select j -> 'delay_limit_minutes' from jsonb_array_elements(pg_temp.board(:a_manager, :ws_pd) -> 'jobs') j
           where j ->> 'job_number' = 'PD-920005'), 'null'::jsonb, 'and no delay limit');

-- ---------------------------------------------------------------- the other company
select is(pg_temp.numbers(pg_temp.board(:b_owner, :ws_pd), 'delivered_jobs'), '{}',
  'another company sees none of this workspace''s delivered orders');
select is(pg_temp.numbers(pg_temp.board(:a_owner, :ws_b), 'delivered_jobs'), '{}',
  'this company sees none of the other workspace''s delivered orders');

-- ---------------------------------------------------------------- switching it off
select is(pg_temp.try_as(:a_owner, format('select public.set_workspace_delivered_column(%L, false)', :ws_pd)), 'ok',
  'the Owner switches the column off');
select is((select is_delivered_column_on from public.workspaces where id = :ws_pd), false, 'it is off');
select is((select count(*)::int from public.activity_log where action = 'jobs.workspace.delivered_column' and record_id = :ws_pd), 1,
  'the change is in the activity log');
select is((select new_values ->> 'is_delivered_column_on' from public.activity_log
           where action = 'jobs.workspace.delivered_column' and record_id = :ws_pd), 'false', 'the log keeps the new value');
select is(pg_temp.numbers(pg_temp.board(:a_reception, :ws_pd), 'delivered_jobs'), '{}', 'off: the board sends no delivered orders');
select is((pg_temp.board(:a_reception, :ws_pd) ->> 'is_delivered_column_on')::boolean, false, 'off: the board says so');
select is((pg_temp.board(:a_reception, :ws_pd) ->> 'completed_today')::int, 1, 'off: today''s delivered count is unchanged');
select is((select count(*)::int from public.jobs where workspace_id = :ws_pd and completed_at is not null), 2,
  'off hides the column only: both delivered orders are still kept');
select is(pg_temp.try_as(:a_owner, format('select public.set_workspace_delivered_column(%L, false)', :ws_pd)), 'ok',
  'switching to the same value again is fine');
select is((select count(*)::int from public.activity_log where action = 'jobs.workspace.delivered_column' and record_id = :ws_pd), 1,
  'and writes no second log row');
select is(pg_temp.try_as(:a_owner, format('select public.set_workspace_delivered_column(%L, true)', :ws_pd)), 'ok',
  'the Owner switches it back on');
select is(pg_temp.numbers(pg_temp.board(:a_reception, :ws_pd), 'delivered_jobs'), array['PD-920003'], 'on again: today''s delivered order is back');

select * from finish();
rollback;
