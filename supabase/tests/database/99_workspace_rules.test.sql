-- Workspace payment stage and workspace rules (Ibrahim 1 Dec 2026, DL-1900 to DL-1909).
-- Cards TC-P3M40-01 to 05. Covers: Owner-only rules (server-side checks are in the settings handler
-- tests), two-company separation, the payment stage rule on every move, Pay Later counting as paid,
-- "field staff may take payment", the per-workspace completion rule and auto-cancel time.
begin;
\ir _fixtures.psql

select plan(63);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_lab '''d1a00000-0000-4000-8000-000000000002'''
\set ws_inj '''d1a00000-0000-4000-8000-000000000003'''
\set ws_b '''e2a00000-0000-4000-8000-000000000001'''

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create function pg_temp.jobs(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.jobs_action(p_session, '198.51.100.61'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

-- A money action as a person: 'ok' or the rule key.
create function pg_temp.mtry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform pg_temp.money(p_action, p_args || jsonb_build_object('request_key', gen_random_uuid()));
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('role', 'none', true);
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.mode(p_key text) returns uuid language sql as $$
  select m.id from public.payment_modes m where m.tenant_id = 'd1000000-0000-4000-8000-000000000000' and m.base_key = p_key
$$;
create function pg_temp.stage(p_ws uuid, p_name text) returns uuid language sql as $$
  select s.id from public.workspace_stages s where s.workspace_id = p_ws and s.name = p_name
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager;
select set_config('request.jwt.claims', '', true);

-- A first entry in a workspace; returns the new job's id.
create function pg_temp.entry(p_ws uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v text;
begin
  v := pg_temp.jobs((select reception from s), 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
                       'mobile', p_mobile, 'customer_name', 'Rule Person ' || p_mobile, 'order_source', 'phone',
                       'needs_text', 'Workspace rules test',
                       'new_address', jsonb_build_object('address_text', '7 Rule Road', 'pin_code', '682020'))));
  if v <> 'ok' then raise exception 'first entry failed: %', v; end if;
  return (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
          where c.mobile = app.normalise_phone(p_mobile, '+91') and j.workspace_id = p_ws);
end;
$$;
create function pg_temp.move(p_session uuid, p_job uuid, p_stage uuid, p_reason text default null) returns text
language sql as $$
  select pg_temp.jobs(p_session, 'move_job_stage',
                      jsonb_build_object('job_id', p_job, 'stage_id', p_stage, 'reason_text', p_reason))
$$;

-- ---------------------------------------------------------------- 1. defaults keep today's behaviour

select is((select count(*)::int from public.workspaces
           where payment_collect_stage_id is null and completion_rule = 'company'
             and is_field_payment_allowed and pending_auto_cancel_at is null),
          (select count(*)::int from public.workspaces), 'every existing workspace keeps today''s behaviour');

-- ---------------------------------------------------------------- 2. only the Owner changes the rules

-- For this test the branch manager's role also has "Manage settings" (as a copied role could).
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select :tenant_a, sp.role_id, 'access.manage_settings', 'full', true from public.staff_profiles sp where sp.id = :a_manager
on conflict (role_id, permission_key) do update set is_granted = true, scope = 'full';

select is(pg_temp.try_as(:a_manager, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                           pg_temp.stage(:ws_inj, 'Ready'), :ws_inj)),
          '42501', 'a manager with Manage settings cannot set the payment stage');
select is(pg_temp.try_as(:a_manager, format($$update public.workspaces set completion_rule = 'assigned_only' where id = %L$$, :ws_inj)),
          '42501', 'nor the completion rule');
select is(pg_temp.try_as(:a_manager, format($$update public.workspaces set is_field_payment_allowed = false where id = %L$$, :ws_inj)),
          '42501', 'nor whether field staff take payment');
select is(pg_temp.try_as(:a_manager, format($$update public.workspaces set pending_auto_cancel_at = '05:00' where id = %L$$, :ws_inj)),
          '42501', 'nor the auto-cancel time');
select is(pg_temp.try_as(:a_manager, $$insert into public.workspaces (tenant_id, display_name, job_number_prefix, completion_rule)
                                       values ('d1000000-0000-4000-8000-000000000000', 'Manager line', 'MGL', 'anyone_allowed')$$),
          '42501', 'nor add a workspace that sets a rule');
select is(pg_temp.try_as(:a_manager, $$insert into public.workspaces (tenant_id, display_name, job_number_prefix, workspace_type)
                                       values ('d1000000-0000-4000-8000-000000000000', 'Manager line', 'MGL', 'service')$$),
          'ok', 'a manager still adds a Service delivery workspace with the company rules');
select is(pg_temp.try_as(:a_manager, format($$update public.workspaces set display_name = 'Injection visits' where id = %L$$, :ws_inj)),
          'ok', 'and still renames a workspace');
select is(pg_temp.try_as(:a_reception, format($$update public.workspaces set completion_rule = 'assigned_only' where id = %L$$, :ws_inj)),
          'ok', 'a person without Manage settings changes nothing (row security), and gets no error');
select is((select completion_rule from public.workspaces where id = :ws_inj), 'company', 'so the rule is unchanged');

-- Own stages for the test: Waiting (On hold) and Packed after Ready.
select is(pg_temp.try_as(:a_owner, format($$insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
                                         values (%1$L, %2$L, 'Waiting', 'on_hold', 'amber', 11),
                                                (%1$L, %2$L, 'Packed', 'ready', 'teal', 12)$$,
                                         :tenant_a, :ws_inj)),
          'ok', 'the Owner adds two stages to the pipeline');

select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                         pg_temp.stage(:ws_lab, 'Ready'), :ws_inj)),
          '23514', 'the payment stage must be a stage of the same workspace');
select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                         pg_temp.stage(:ws_inj, 'New'), :ws_inj)),
          '23514', 'New cannot be the payment stage');
select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                         pg_temp.stage(:ws_inj, 'Waiting'), :ws_inj)),
          '23514', 'nor an On hold stage');
select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                         pg_temp.stage(:ws_inj, 'Ready'), :ws_inj)),
          'ok', 'the Owner collects payment at Ready');
select is((select l.action from public.activity_log l where l.record_id = :ws_inj order by l.created_at desc, l.id desc limit 1),
          'jobs.workspace.updated', 'the change is in the activity log');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_stages set is_hidden = true where id = %L$$,
                                         pg_temp.stage(:ws_inj, 'Ready'))),
          '23514', 'the payment stage cannot be hidden');

-- ---------------------------------------------------------------- 3. the other company

select is(pg_temp.value_as(:b_owner, format($$with u as (update public.workspaces set completion_rule = 'anyone_allowed',
                                                         payment_collect_stage_id = null where id = %L returning 1)
                                             select count(*)::text from u$$, :ws_inj)),
          '0', 'another company''s Owner cannot change this company''s workspace rules');
select is(pg_temp.value_as(:b_owner, format($$select count(*)::text from public.workspaces where id = %L$$, :ws_inj)),
          '0', 'nor read them');
select is(pg_temp.try_as(:b_owner, format($$update public.workspaces set payment_collect_stage_id = %L where id = %L$$,
                                         pg_temp.stage(:ws_inj, 'Ready'), :ws_b)),
          '23514', 'nor point its own workspace at this company''s stage');

-- ---------------------------------------------------------------- 4. the payment stage on every move

create temp table j as select pg_temp.entry(:ws_inj, '9811100401') as one;

select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Ready')),
          'ok', 'an unpaid order moves into the payment stage');
select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Packed')),
          'payment_due', 'but not past it while nothing is entered or paid');
select throws_ok(format($$update public.jobs set stage_id = %L where id = %L$$, pg_temp.stage(:ws_inj, 'Packed'), (select one from j)),
          '23514', null, 'even a direct change by the database owner is refused');
select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Waiting'), 'Customer asked to wait'),
          'ok', 'On hold is never blocked');
select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Packed')),
          'payment_due', 'leaving On hold to a later stage is checked');

select is(pg_temp.mtry(:a_manager, 'add_invoice_row', jsonb_build_object('job_id', (select one from j),
                                                                       'invoice_number', 'INV-WR1', 'amount', '500')),
          'ok', 'the invoice is entered');
select is(pg_temp.mtry(:a_reception, 'record_payment', jsonb_build_object('job_id', (select one from j), 'kind', 'final',
                                                                        'payment_mode_id', pg_temp.mode('upi'), 'amount', '200')),
          'ok', 'part of it is paid');
select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Packed')),
          'payment_due', 'a balance still due keeps it at the payment stage');

update public.tenant_settings set is_pay_later_on = true, pay_later_default_limit_amount = 5000 where tenant_id = :tenant_a;
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'pay_later';
select is(pg_temp.mtry(:a_reception, 'record_payment', jsonb_build_object('job_id', (select one from j), 'kind', 'final',
                                                                        'payment_mode_id', pg_temp.mode('pay_later'), 'amount', '300')),
          'ok', 'the rest goes on Pay Later');
select is(pg_temp.move((select reception from s), (select one from j), pg_temp.stage(:ws_inj, 'Packed')),
          'ok', 'Pay Later counts as paid: the order moves on');
select is(pg_temp.value_as(:a_reception, format($$select public.money_job_payment(%L) -> 'collect_stage' ->> 'name'$$, (select one from j))),
          'Ready', 'the payment panel says where payment is collected');

-- ---------------------------------------------------------------- 5. field staff may take payment

create temp table j2 as select pg_temp.entry(:ws_inj, '9811100402') as two;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, (select two from j2), :a_field1, 'assigned');
select is(pg_temp.mtry(:a_manager, 'add_invoice_row', jsonb_build_object('job_id', (select two from j2),
                                                                       'invoice_number', 'INV-WR2', 'amount', '400')),
          'ok', 'a second order with an invoice and a field person on it');

select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set is_field_payment_allowed = false where id = %L$$, :ws_inj)),
          'ok', 'the Owner says this workspace takes payment at the desk only');
select is(pg_temp.mtry(:a_field1, 'record_payment', jsonb_build_object('job_id', (select two from j2), 'kind', 'final',
                                                                     'payment_mode_id', pg_temp.mode('cash'), 'amount', '100')),
          'field_payment_off', 'the field person cannot take the payment');
select is(pg_temp.mtry(:a_reception, 'record_payment', jsonb_build_object('job_id', (select two from j2), 'kind', 'advance',
                                                                        'payment_mode_id', pg_temp.mode('cash'), 'amount', '100',
                                                                        'collected_by_staff_id', :a_field1)),
          'field_payment_off', 'nor can the desk record cash as held by the field person');
select is(pg_temp.mtry(:a_reception, 'record_payment', jsonb_build_object('job_id', (select two from j2), 'kind', 'advance',
                                                                        'payment_mode_id', pg_temp.mode('cash'), 'amount', '100')),
          'ok', 'the desk takes it as its own');
select is(pg_temp.value_as(:a_field1, format($$select public.money_job_payment(%L) ->> 'can_collect'$$, (select two from j2))),
          'false', 'the field phone is told it cannot collect here');
select is(pg_temp.value_as(:a_reception, format($$select public.money_job_payment(%L) ->> 'can_collect'$$, (select two from j2))),
          'true', 'the desk is told it can');
select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set is_field_payment_allowed = true where id = %L$$, :ws_inj)),
          'ok', 'switched back on');
select is(pg_temp.mtry(:a_field1, 'record_payment', jsonb_build_object('job_id', (select two from j2), 'kind', 'advance',
                                                                     'payment_mode_id', pg_temp.mode('cash'), 'amount', '50')),
          'ok', 'the field person takes payment again');

-- ---------------------------------------------------------------- 6. who may complete, per workspace

select is(app.workspace_assigned_only(:tenant_a, :ws_inj), false, 'a workspace follows the company switch (off)');
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(app.workspace_assigned_only(:tenant_a, :ws_inj), true, 'and follows it when it is on');
select is(pg_temp.try_as(:a_owner, format($$update public.workspaces set completion_rule = 'anyone_allowed' where id = %L$$, :ws_inj)),
          'ok', 'the Owner lets anyone allowed by their role complete in this workspace');
select is(app.workspace_assigned_only(:tenant_a, :ws_inj), false, 'the workspace choice wins over the company switch');
select is(app.workspace_assigned_only(:tenant_a, :ws_lab), true, 'other workspaces still follow the company');

select pg_temp.money_settle(:a_manager, (select two from j2));
select is(pg_temp.move((select reception from s), (select two from j2), pg_temp.stage(:ws_inj, 'Completed')),
          'ok', 'so the desk completes an order with a field person on it, though the company switch is on');

-- ---------------------------------------------------------------- 7. auto-cancel time per workspace

update public.workspaces set is_pending_leads_on = true where id in (:ws_inj, :ws_lab);
create temp table pl as
select pg_temp.entry(:ws_inj, '9811100403') as inj, pg_temp.entry(:ws_lab, '9811100404') as lab;
-- The workspace's time is an hour from now; the company's is two hours from now (company time zone).
update public.workspaces
set pending_auto_cancel_at = date_trunc('minute', (now() + interval '1 hour') at time zone 'Asia/Kolkata')::time
where id = :ws_inj;
update public.tenant_settings
set pending_auto_cancel_at = date_trunc('minute', (now() + interval '2 hours') at time zone 'Asia/Kolkata')::time
where tenant_id = :tenant_a;
select ok(app.run_pending_lead_auto_cancel(now() + interval '90 minutes') >= 1, 'the daily run cancels something');
select ok((select cancelled_at is not null from public.jobs where id = (select inj from pl)),
          'a pending lead is cancelled at its workspace''s own time');
select ok((select cancelled_at is null from public.jobs where id = (select lab from pl)),
          'a workspace without its own time keeps the company time');

-- ---------------------------------------------------------------- 8. the pipeline order and the payment stage (review B1, N1)

update public.workspaces set is_field_payment_allowed = false where id = :ws_inj;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, (select one from j), :a_field1, 'assigned');
select is(pg_temp.value_as(:a_field1, format($$select public.money_job_panel(%L) -> 'can' ->> 'final'$$, (select one from j))),
          'false', 'in a desk-only workspace the job panel does not offer the field person to collect');
update public.workspaces set is_field_payment_allowed = true where id = :ws_inj;

select is(pg_temp.try_as(:a_manager, format($$update public.workspace_stages set sort_order = 999990 where id = %L$$,
                                           pg_temp.stage(:ws_inj, 'Ready'))),
          '42501', 'a manager cannot move the payment stage past the others');
select is(pg_temp.try_as(:a_manager, format($$select public.reorder_workspace_stages(%L, array[%L, %L, %L, %L, %L]::uuid[])$$, :ws_inj,
                                           pg_temp.stage(:ws_inj, 'Waiting'), pg_temp.stage(:ws_inj, 'Ready'), pg_temp.stage(:ws_inj, 'Packed'),
                                           pg_temp.stage(:ws_inj, 'Dispatched'), pg_temp.stage(:ws_inj, 'Started'))),
          '42501', 'nor re-order a stage from after payment to before it');
select is(pg_temp.try_as(:a_manager, format($$select public.reorder_workspace_stages(%L, array[%L, %L, %L, %L, %L]::uuid[])$$, :ws_inj,
                                           pg_temp.stage(:ws_inj, 'Ready'), pg_temp.stage(:ws_inj, 'Packed'), pg_temp.stage(:ws_inj, 'Waiting'),
                                           pg_temp.stage(:ws_inj, 'Started'), pg_temp.stage(:ws_inj, 'Dispatched'))),
          'ok', 'a manager still re-orders stages on the same side of the payment stage');
select is((select array_agg(name order by sort_order)::text from public.workspace_stages where workspace_id = :ws_inj and sort_order between 1 and 999998),
          '{Ready,Packed,Waiting,Started,Dispatched}', 'and the order is saved');
select is(pg_temp.try_as(:a_owner, format($$select public.reorder_workspace_stages(%L, array[%L, %L, %L, %L, %L]::uuid[])$$, :ws_inj,
                                         pg_temp.stage(:ws_inj, 'Packed'), pg_temp.stage(:ws_inj, 'Ready'), pg_temp.stage(:ws_inj, 'Waiting'),
                                         pg_temp.stage(:ws_inj, 'Dispatched'), pg_temp.stage(:ws_inj, 'Started'))),
          'ok', 'the Owner may move a stage across the payment stage');

select is(pg_temp.try_as(:a_owner, format($$insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
                                         values (%L, %L, 'Prep', 'ready', 'grey', 15)$$, :tenant_a, :ws_inj)),
          'ok', 'the Owner adds a stage before the payment stage');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_stages set is_hidden = true where id = %L$$, pg_temp.stage(:ws_inj, 'Prep'))),
          'ok', 'and hides it');
select is(pg_temp.try_as(:a_manager, format($$update public.workspace_stages set is_hidden = false where id = %L$$, pg_temp.stage(:ws_inj, 'Prep'))),
          '42501', 'a manager cannot show a hidden stage that sits before the payment stage (review B2)');
select is(pg_temp.try_as(:a_manager, format($$insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
                                           values (%L, %L, 'Working early', 'in_progress', 'grey', 16)$$, :tenant_a, :ws_inj)),
          '42501', 'nor add a stage before it (review B2)');
select is(pg_temp.try_as(:a_manager, format($$insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
                                           values (%L, %L, 'Packed again', 'ready', 'grey', 900000)$$, :tenant_a, :ws_inj)),
          'ok', 'a manager still adds a stage after it, as the screen does');

-- Review B3: a stage sharing the payment stage's position counts as before it.
select is(pg_temp.try_as(:a_manager, format($$insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
                                           values (%L, %L, 'Tie', 'in_progress', 'grey', %s)$$, :tenant_a, :ws_inj,
                                           (select sort_order from public.workspace_stages where id = pg_temp.stage(:ws_inj, 'Ready')))),
          '42501', 'a manager cannot add a stage at the payment stage''s position (review B3)');
select is(pg_temp.try_as(:a_manager, format($$update public.workspace_stages set sort_order = %s where id = %L$$,
                                           (select sort_order from public.workspace_stages where id = pg_temp.stage(:ws_inj, 'Ready')),
                                           pg_temp.stage(:ws_inj, 'Started'))),
          '42501', 'nor move a later stage onto it (review B3)');
select is(pg_temp.try_as(:a_manager, format($$select public.reorder_workspace_stages(%L, array[%L, %L, %L, %L, %L, %L, %L]::uuid[])$$, :ws_inj,
                                           pg_temp.stage(:ws_inj, 'Packed'), pg_temp.stage(:ws_inj, 'Prep'), pg_temp.stage(:ws_inj, 'Ready'),
                                           pg_temp.stage(:ws_inj, 'Waiting'), pg_temp.stage(:ws_inj, 'Started'), pg_temp.stage(:ws_inj, 'Dispatched'),
                                           pg_temp.stage(:ws_inj, 'Packed again'))),
          'ok', 'a manager still re-orders while a hidden stage sits before the payment stage (review N8)');

select * from finish();
rollback;
