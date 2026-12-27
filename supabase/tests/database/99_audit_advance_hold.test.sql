-- Audit CON-05 (DL-5340, card TC-P17M1-03): "Hold dispatch until the advance is paid", a
-- workspace switch, off by default. With it on, an advance order cannot move to Dispatched or
-- In progress until money is recorded on its bill; completing, moving back and cancelling are
-- never held; only the Owner changes the switch.
begin;
\ir _fixtures.psql

select plan(35);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

-- They look things up as the test runner, because the server role opens no table (DL-5945).
create function pg_temp.job(p_number text) returns uuid language sql security definer as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.stage(p_tag text) returns uuid
language sql security definer as $$ select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = p_tag order by sort_order limit 1 $$;
-- A tag, or second_hold for the workspace's second On hold stage.
create function pg_temp.stage_named(p_name text) returns uuid
language sql as $$ select case when p_name = 'second_hold'
  then (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and name = 'Second hold')
  else pg_temp.stage(p_name) end $$;
create function pg_temp.new_job(p_number text, p_tag text default 'ready') returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
          'd1a00000-0000-4000-8000-000000000001', p_number, 'd1d00000-0000-4000-8000-000000000001',
          (select a.id from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000001' limit 1),
          false, current_date, 'Advance hold test', false, pg_temp.stage(p_tag),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  insert into public.job_custom_values (tenant_id, job_id, field_id, value_bool)
  select f.tenant_id, v, f.id, true from public.workspace_custom_fields f
  where f.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and f.required_before_stage_id is not null;
  insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', v, true);
  return v;
end;
$$;
-- Moves a job's stage; answers ok or the refusal's hint.
create function pg_temp.move(p_number text, p_tag text) returns text
language plpgsql as $$
declare v_hint text;
begin
  update public.jobs set stage_id = pg_temp.stage(p_tag) where job_number = p_number;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.as_user(p_user uuid, p_sql text) returns text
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
create function pg_temp.pay_advance(p_number text) returns text
language plpgsql as $$
declare
  v_session uuid; v_hint text;
  v_cash uuid := (select m.id from public.payment_modes m
                  where m.tenant_id = 'd1000000-0000-4000-8000-000000000000' and m.base_key = 'cash');
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.98'::inet, 'record_payment',
      jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', 'advance', 'amount', '50',
                         'request_key', gen_random_uuid(),
                         'payment_mode_id', v_cash));
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;

-- ---------------------------------------------------------------- the switch
select is((select is_advance_hold_dispatch from public.workspaces where id = :ws_pd), false, 'the switch is off by default');
-- For this test the branch manager's role also has "Manage settings" (as a copied role could).
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select :tenant_a, sp.role_id, 'access.manage_settings', 'full', true from public.staff_profiles sp where sp.id = :a_manager
on conflict (role_id, permission_key) do update set is_granted = true, scope = 'full';
select is(pg_temp.as_user(:a_manager, format('update public.workspaces set is_advance_hold_dispatch = true where id = %L', :ws_pd)),
  '42501', 'a branch manager cannot switch it on');
select is(pg_temp.as_user(:a_owner, format('update public.workspaces set is_advance_hold_dispatch = true where id = %L', :ws_pd)),
  'ok', 'the Owner switches it on');
select is((select is_advance_hold_dispatch from public.workspaces where id = :ws_pd), true, 'and it is stored');

-- ---------------------------------------------------------------- held until paid
select pg_temp.new_job('PD-995001');
select is(pg_temp.move('PD-995001', 'dispatched'), 'advance_unpaid', 'an unpaid advance order cannot be dispatched');
select is(pg_temp.move('PD-995001', 'in_progress'), 'advance_unpaid', 'nor started without dispatch');
select is((select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.job_number = 'PD-995001'),
  'ready', 'it stays at Ready');
select is(pg_temp.pay_advance('PD-995001'), 'ok', 'the advance is taken');
select pg_temp.with_bill(pg_temp.job('PD-995001'));
select is(pg_temp.move('PD-995001', 'dispatched'), 'ok', 'then it leaves');

-- ---------------------------------------------------------------- what is never held
select pg_temp.new_job('PD-995002');
insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance, created_at)
values (:tenant_a, :a_branch_parent, pg_temp.job('PD-995002'), false, now() + interval '1 second');
select pg_temp.with_bill(pg_temp.job('PD-995002'));
select is(pg_temp.move('PD-995002', 'dispatched'), 'ok', 'an order paid on delivery is never held');

select pg_temp.new_job('PD-995003');
select is(pg_temp.move('PD-995003', 'cancelled'), 'ok', 'an unpaid advance order can still be cancelled');

select pg_temp.new_job('PD-995005', 'dispatched');
select is(pg_temp.move('PD-995005', 'in_progress'), 'ok', 'an order already out moves on to In progress without being held');

-- Brought back or put on hold through the real stage move (the branch manager's or Owner's step back).
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
values (:tenant_a, :ws_pd, 'On hold', 'on_hold', 15);
create function pg_temp.staff_move(p_number text, p_tag text) returns text
language plpgsql as $$
declare v_hint text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform set_config('role', 'service_role', true);
  begin
    perform public.move_job_stage(pg_temp.job(p_number), pg_temp.stage(p_tag), 'Customer asked to wait');
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

select pg_temp.new_job('PD-995006', 'dispatched');
update public.jobs set dispatched_at = now(), started_at = now() where job_number = 'PD-995006';
select is(pg_temp.staff_move('PD-995006', 'on_hold'), 'ok', 'an order that is out is put on hold');
select is(pg_temp.move('PD-995006', 'dispatched'), 'ok', 'and resumes without being held');
select is(pg_temp.staff_move('PD-995006', 'on_hold'), 'ok', 'put on hold again');
select is(pg_temp.staff_move('PD-995006', 'ready'), 'ok', 'and brought back to Ready');
select is(pg_temp.move('PD-995006', 'dispatched'), 'advance_unpaid',
  'brought back to Ready, a dispatched and started order is checked again before it leaves');
select is(pg_temp.move('PD-995006', 'in_progress'), 'advance_unpaid', 'nor can it be started again unpaid');

select pg_temp.new_job('PD-995008');
insert into public.job_stage_history (tenant_id, branch_id, job_id, event, from_stage_id, to_stage_id, created_at)
values (:tenant_a, :a_branch_parent, pg_temp.job('PD-995008'), 'moved', pg_temp.stage('ready'), pg_temp.stage('on_hold'), now());
update public.jobs set stage_id = pg_temp.stage('on_hold') where job_number = 'PD-995008';
select is(pg_temp.move('PD-995008', 'dispatched'), 'advance_unpaid', 'an order put on hold before it ever left is still held');

-- A cancellation asked for and refused writes stage rows from On hold to On hold: still resumes if it was out.
create function pg_temp.cancel_refused(p_number text) returns text
language plpgsql as $$
declare v_hint text; v_answer text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  perform set_config('role', 'service_role', true);
  begin
    v_answer := public.cancel_job(pg_temp.job(p_number), 'not_reachable');
    perform set_config('role', 'none', true);
    perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
    perform set_config('role', 'service_role', true);
    perform public.decide_cancellation(pg_temp.job(p_number), false, 'Call again');
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  return v_answer;
end;
$$;
update public.tenant_settings set cancellation_control = 'needs_approval' where tenant_id = :tenant_a;
select pg_temp.new_job('PD-995009', 'dispatched');
select is(pg_temp.staff_move('PD-995009', 'on_hold'), 'ok', 'another order that is out is put on hold');
select is(pg_temp.cancel_refused('PD-995009'), 'requested', 'its cancellation is asked for and refused');
select ok((select count(*) > 0 from public.job_stage_history h where h.job_id = pg_temp.job('PD-995009')
           and h.from_stage_id = h.to_stage_id), 'which leaves On hold to On hold rows in the history');
select is(pg_temp.move('PD-995009', 'dispatched'), 'ok', 'it still resumes without being held');
select is(pg_temp.cancel_refused('PD-995008'), 'requested', 'the same for the order that never left');
select is(pg_temp.move('PD-995008', 'dispatched'), 'advance_unpaid', 'which is still held');

-- The latest move decides, so these histories carry their own times (one transaction has one now()).
-- p_path is the list of stages the order went through, oldest first; it now stands On hold.
create function pg_temp.held_after(p_number text, p_path text[]) returns text
language plpgsql as $$
declare v_job uuid; i int;
begin
  v_job := pg_temp.new_job(p_number);
  for i in 2 .. array_length(p_path, 1) loop
    insert into public.job_stage_history (tenant_id, branch_id, job_id, event, from_stage_id, to_stage_id, created_at)
    values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', v_job, 'moved',
            pg_temp.stage_named(p_path[i - 1]), pg_temp.stage_named(p_path[i]),
            now() - interval '1 hour' + i * interval '1 minute');
  end loop;
  update public.jobs set stage_id = pg_temp.stage_named(p_path[array_length(p_path, 1)]) where id = v_job;
  return pg_temp.move(p_number, 'dispatched');
end;
$$;
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
values (:tenant_a, :ws_pd, 'Second hold', 'on_hold', 16);
select is(pg_temp.held_after('PD-995010', array['ready', 'dispatched', 'on_hold', 'on_hold', 'on_hold']), 'ok',
  'out, on hold, cancellation refused: resumes');
select is(pg_temp.held_after('PD-995011', array['ready', 'dispatched', 'in_progress', 'on_hold']), 'ok',
  'started, on hold: resumes');
select is(pg_temp.held_after('PD-995012', array['ready', 'dispatched', 'on_hold', 'second_hold']), 'ok',
  'out, on hold, moved to a second On hold stage: resumes');
select is(pg_temp.held_after('PD-995013', array['ready', 'dispatched', 'on_hold', 'ready', 'on_hold']), 'advance_unpaid',
  'out, back to Ready, on hold again: held');
select is(pg_temp.held_after('PD-995014', array['ready', 'dispatched', 'in_progress', 'ready', 'on_hold', 'on_hold']), 'advance_unpaid',
  'started, back to Ready, on hold, cancellation refused: held');
select is(pg_temp.held_after('PD-995015', array['ready', 'on_hold', 'ready', 'dispatched', 'on_hold']), 'ok',
  'on hold before leaving, then out, then on hold: resumes');
select is(pg_temp.held_after('PD-995016', array['ready', 'on_hold', 'second_hold', 'on_hold']), 'advance_unpaid',
  'never left, moved between two On hold stages: held');

select pg_temp.new_job('PD-995007');
select set_config('app.demo_loading', 'on', true);
select is(pg_temp.move('PD-995007', 'dispatched'), 'ok', 'the daily demo loader is not held');
select set_config('app.demo_loading', 'off', true);

update public.workspaces set is_advance_hold_dispatch = false where id = :ws_pd;
select pg_temp.new_job('PD-995004');
select pg_temp.with_bill(pg_temp.job('PD-995004'));
select is(pg_temp.move('PD-995004', 'dispatched'), 'ok', 'with the switch off an unpaid advance order leaves (DL-859)');

-- ---------------------------------------------------------------- separation
select is((select count(*) from public.workspaces where tenant_id = :tenant_b and is_advance_hold_dispatch), 0::bigint,
  'company B''s workspaces are untouched');

select * from finish();
rollback;
