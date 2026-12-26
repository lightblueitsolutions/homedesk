-- M4B, card TC-P22M4-03 (DL-5922): the person in charge of a child location approves its cancellations and
-- corrects its finished orders when the two switches of that location are on.
begin;
\ir _fixtures.psql

select plan(50);

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
-- A save through a server door: 'ok', or the rule that refused.
create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid := pg_temp.session_of(p_user);
begin
  execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.46'::inet, p_action, p_args;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_,]+$' then v_hint else v_state end;
end;
$$;
-- A read or a write on a table, or a browser function, as a signed-in person.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  execute p_sql into v;
  reset role;
  return v;
end;
$$;
create function pg_temp.write_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_rows integer;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  begin
    execute p_sql;
    get diagnostics v_rows = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    reset role;
    return v_state;
  end;
  reset role;
  return v_rows::text;
end;
$$;
-- An order taken by the Super Admin, no longer a lead.
create function pg_temp.entry(p_branch uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  v_id := (public.jobs_action(pg_temp.session_of('d1c00000-0000-4000-8000-000000000001'), '198.51.100.46'::inet, 'create_first_entry',
    jsonb_build_object('entry', jsonb_build_object('branch_id', p_branch, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
      'mobile', p_mobile, 'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes',
      'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) #>> '{data,jobs,0,id}')::uuid;
  if (select is_pending_lead from public.jobs where id = v_id) then
    perform public.jobs_action(pg_temp.session_of('d1c00000-0000-4000-8000-000000000001'), '198.51.100.46'::inet, 'confirm_pending_lead', jsonb_build_object('job_id', v_id));
  end if;
  return v_id;
end;
$$;
create function pg_temp.finish(p_job uuid, p_ago interval default interval '1 hour') returns void language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed'),
    completed_at = now() - p_ago, completed_by = 'd1c00000-0000-4000-8000-000000000001' where j.id = p_job
$$;

-- The receptionist works at both locations and is in charge of the child one. The role has neither right.
update public.tenant_settings set cancellation_control = 'needs_approval' where tenant_id = :tenant_a;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_reception, :a_branch_child), (:tenant_a, :a_cashier, :a_branch_child);
update public.branches set in_charge_staff_id = :a_reception where id = :a_branch_child;
create temp table o as select 'child' as what, pg_temp.entry(:a_branch_child, '9811100101') as id
union all select 'child2', pg_temp.entry(:a_branch_child, '9811100102') union all select 'parent', pg_temp.entry(:a_branch_parent, '9811100103')
union all select 'done', pg_temp.entry(:a_branch_child, '9811100104') union all select 'old', pg_temp.entry(:a_branch_child, '9811100105')
union all select 'done_parent', pg_temp.entry(:a_branch_parent, '9811100106');
create function pg_temp.id_of(p text) returns uuid language sql as $$ select id from o where what = p $$;
create function pg_temp.cancel(p_user uuid, p text) returns text language sql as $$
  select pg_temp.act('jobs_action', p_user, 'cancel_job', jsonb_build_object('job_id', pg_temp.id_of(p), 'reason', 'not_reachable')) $$;
create function pg_temp.decide(p_user uuid, p text, p_yes boolean) returns text language sql as $$
  select pg_temp.act('jobs_action', p_user, 'decide_cancellation', jsonb_build_object('job_id', pg_temp.id_of(p), 'approve', p_yes)) $$;
create function pg_temp.edit(p_user uuid, p text) returns text language sql as $$
  select pg_temp.act('jobs_action', p_user, 'update_job_request', jsonb_build_object('job_id', pg_temp.id_of(p), 'patch', jsonb_build_object('needs_text', 'Three boxes'))) $$;
create function pg_temp.button(p_user uuid, p text) returns text language sql as $$
  select pg_temp.read_as(p_user, format('select public.job_extras(%L, true)', pg_temp.id_of(p))) ->> 'may_decide_cancellation' $$;
create function pg_temp.told(p_user uuid, p text) returns integer language sql as $$
  select count(*)::int from public.notifications n where n.recipient_staff_id = p_user and n.event_key = 'jobs.cancel_requested' and n.record_id = pg_temp.id_of(p) $$;
grant select on o to authenticated;

-- ---------------------------------------------------------------- both switches off: as before
select is(pg_temp.cancel(:a_cashier, 'child'), 'ok', 'a cashier asks to cancel an order of the child location');
select is((select cancel_requested_by from public.jobs where id = pg_temp.id_of('child')), :a_cashier::uuid, 'which waits for approval');
select is(pg_temp.told(:a_reception, 'child'), 0, 'the person in charge is not told');
select is(pg_temp.decide(:a_reception, 'child', true), 'not_allowed', 'and cannot approve it');
select is(pg_temp.button(:a_reception, 'child'), 'false', 'so the order page has no button for it');
select pg_temp.finish(pg_temp.id_of('done')), pg_temp.finish(pg_temp.id_of('old'), interval '30 days'), pg_temp.finish(pg_temp.id_of('done_parent'));
select is(pg_temp.edit(:a_reception, 'done'), 'edit_closed', 'nor correct a finished order');

-- ---------------------------------------------------------------- approving cancellations
update public.branches set is_in_charge_cancel_approver = true where id = :a_branch_child;
select is(pg_temp.edit(:a_reception, 'done'), 'edit_closed', 'one switch does not turn on the other');
select is(pg_temp.button(:a_reception, 'child'), 'true', 'with the switch on the order page shows the choice');
select is(pg_temp.button(:a_cashier, 'child'), 'false', 'to the person in charge alone');
select is(pg_temp.decide(:a_cashier, 'child', true), 'not_allowed', 'a colleague still cannot approve');
select is(pg_temp.decide(:a_field1, 'child', true), 'not_found', 'nor can field staff');
select is(pg_temp.decide(:a_reception, 'child', true), 'ok', 'the person in charge approves');
select isnt((select cancelled_at from public.jobs where id = pg_temp.id_of('child')), null, 'and the order is cancelled');
select is(pg_temp.cancel(:a_cashier, 'parent'), 'ok', 'an order of the main location waits too');
select is(pg_temp.decide(:a_reception, 'parent', true), 'not_allowed', 'the person in charge of the child location does not approve that one');
select is(pg_temp.button(:a_reception, 'parent'), 'false', 'and sees no button there');

select is(pg_temp.cancel(:a_reception, 'child2'), 'ok', 'the person in charge asks for a cancellation');
select is((select cancelled_at from public.jobs where id = pg_temp.id_of('child2')), null, 'which waits like any other');
select is(pg_temp.decide(:a_reception, 'child2', true), 'own_request', 'nobody approves their own request');
select is(pg_temp.decide(:a_reception, 'child2', false), 'ok', 'but may take it back');
select is(pg_temp.cancel(:a_cashier, 'child2'), 'ok', 'a colleague asks again');
select is(pg_temp.told(:a_reception, 'child2'), 1, 'and now the person in charge is told');

-- A limit on that person wins.
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_reception, :a_branch_child, 'jobs');
select isnt(pg_temp.decide(:a_reception, 'child2', true), 'ok', 'with Orders switched off there for them, the switch gives nothing');
delete from public.staff_module_exclusions where staff_id = :a_reception;
update public.branches set in_charge_staff_id = :a_cashier where id = :a_branch_child;
select is(pg_temp.decide(:a_reception, 'child2', true), 'not_allowed', 'the right goes with the post: a former person in charge has it no more');
update public.branches set in_charge_staff_id = :a_reception where id = :a_branch_child;

-- ---------------------------------------------------------------- correcting finished orders
update public.branches set is_in_charge_cancel_approver = false, is_in_charge_completed_editor = true where id = :a_branch_child;
select is(pg_temp.decide(:a_reception, 'child2', true), 'not_allowed', 'the second switch does not give the first');
select is(pg_temp.edit(:a_reception, 'done'), 'ok', 'the person in charge corrects a finished order');
select is((select needs_text from public.jobs where id = pg_temp.id_of('done')), 'Three boxes', 'and it is saved');
select is(pg_temp.edit(:a_cashier, 'done'), 'edit_closed', 'a colleague cannot');
select is(pg_temp.edit(:a_reception, 'old'), 'edit_closed', 'not after the days a branch manager has');
select is(pg_temp.edit(:a_reception, 'done_parent'), 'edit_closed', 'and not at the main location');
select is(pg_temp.read_as(:a_reception, format('select public.job_sheet(%L)', pg_temp.id_of('done'))) ->> 'id' is not null
       or pg_temp.read_as(:a_reception, format('select public.job_sheet(%L)', pg_temp.id_of('done'))) is not null, true, 'the order page opens for them');
create function pg_temp.shares_right(p_user uuid) returns boolean language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (select app.earnings_may_set_shares(j) from public.jobs j where j.id = pg_temp.id_of('done'));
end;
$$;
select is(pg_temp.shares_right(:a_reception), false, 'the pay shares of the team are not part of it');
select is(pg_temp.shares_right(:a_owner), true, 'the Super Admin keeps them');
update public.branches set is_active = false where id = :a_branch_child;
select isnt(pg_temp.edit(:a_reception, 'done'), 'ok', 'a location that is switched off gives no rights');

-- ---------------------------------------------------------------- someone who does not work there, or may not see its orders
update public.branches set is_active = true, is_in_charge_cancel_approver = false, is_in_charge_completed_editor = false where id = :a_branch_child;
create function pg_temp.save_branch(p_staff uuid, p_can jsonb) returns text language sql as $$
  select pg_temp.act('admin_action', 'd1c00000-0000-4000-8000-000000000001', 'save_branch', (
    select jsonb_build_object('branch_id', b.id, 'name', b.name, 'trade_name', b.trade_name, 'type_label', b.type_label, 'parent_branch_id', b.parent_branch_id, 'branch_code', b.branch_code,
      'address_line1', b.address_line1, 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', b.pin_code, 'phone', '4840000009', 'contact_email', 'a@example.com', 'is_active', true,
      'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'manager_ids', '[]'::jsonb, 'comparison_manager_ids', '[]'::jsonb,
      'in_charge_staff_id', p_staff, 'in_charge_can', p_can)
    from public.branches b where b.id = 'd1b00000-0000-4000-8000-000000000002')) $$;
update public.staff_branches set is_active = false where staff_id = :a_cashier and branch_id = :a_branch_child;
select is(pg_temp.save_branch(:a_cashier, '[]'), 'ok', 'anyone of the company can be named as the person in charge');
select is(pg_temp.save_branch(:a_cashier, '["cancel_approver"]'), 'in_charge_not_here', 'but gets the right to approve only when they work there');
select is(pg_temp.save_branch(:a_field1, '["completed_editor"]'), 'in_charge_not_here', 'and may see its orders');
select is(pg_temp.save_branch(:a_reception, '["cancel_approver", "completed_editor"]'), 'ok', 'as this person does');
select is(pg_temp.save_branch(:a_owner, '["cancel_approver"]'), 'ok', 'or a Super Admin, who sees every location');
select is(pg_temp.save_branch(:a_reception, '["cancel_approver"]'), 'ok', 'back to the first');
update public.staff_branches set is_active = false where staff_id = :a_reception and branch_id = :a_branch_child;
insert into o select 'later', pg_temp.entry(:a_branch_child, '9811100107');
select pg_temp.act('jobs_action', :a_owner, 'cancel_job', '{}');
update public.staff_branches set is_active = true where staff_id = :a_cashier and branch_id = :a_branch_child;
select is(pg_temp.cancel(:a_cashier, 'later'), 'ok', 'after they moved to another location a cancellation is asked for');
select is(pg_temp.told(:a_reception, 'later'), 0, 'they are not told of what they can no longer open');

select isnt(pg_temp.decide(:a_reception, 'later', true), 'ok', 'cannot approve it');
insert into o select 'later_done', pg_temp.entry(:a_branch_child, '9811100108');
select pg_temp.finish(pg_temp.id_of('later_done'));
update public.jobs set first_entry_by = :a_reception where id in (pg_temp.id_of('later'), pg_temp.id_of('later_done'));
alter table public.branches disable trigger branches_in_charge;
update public.branches set is_in_charge_completed_editor = true where id = :a_branch_child;
alter table public.branches enable trigger branches_in_charge;
select isnt(pg_temp.decide(:a_reception, 'later', true), 'ok', 'also not for an order they took themselves');
select isnt(pg_temp.edit(:a_reception, 'later_done'), 'ok', 'nor correct a finished one');
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_a;
select isnt(pg_temp.decide(:a_reception, 'later', true), 'ok', 'and the single front desk does not bring it back');
select isnt(pg_temp.edit(:a_reception, 'later_done'), 'ok', 'neither right');
update public.tenant_settings set is_front_desk_hub_tenant_wide = false where tenant_id = :tenant_a;

-- The manager of the main location may name the person in charge, not hand these rights to just anyone.
create function pg_temp.name_as_manager(p_staff uuid) returns text language plpgsql as $$
declare v_hint text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002');
  set local role authenticated;
  update public.branches set in_charge_staff_id = p_staff where id = 'd1b00000-0000-4000-8000-000000000002';
  reset role;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  reset role;
  return coalesce(nullif(v_hint, ''), sqlstate);
end;
$$;
select is(pg_temp.name_as_manager(:a_field1), 'in_charge_not_here', 'not by a direct write either');
select is(pg_temp.name_as_manager(:a_cashier), 'ok', 'someone who works there can be named');
update public.branches set is_in_charge_cancel_approver = false, is_in_charge_completed_editor = false where id = :a_branch_child;
select is(pg_temp.name_as_manager(:a_field1), 'ok', 'and anyone while both switches are off');

select * from finish();
rollback;
