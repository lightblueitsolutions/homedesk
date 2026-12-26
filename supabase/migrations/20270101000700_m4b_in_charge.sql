-- M4B, card TC-P22M4-03 (DL-5922). Two switches of a child location that saved and changed nothing
-- (Phase 1 section 4.5): its person in charge may approve cancellations, and may correct finished orders.
-- That location only, inside the same number of days as a branch manager, never where Orders is switched
-- off for them, and nobody approves a cancellation they asked for themselves.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

-- The two switches are of use only to someone who works at the location and may see its orders.
create function app.in_charge_can_act(p_tenant_id uuid, p_staff_id uuid, p_branch_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_staff_id in (select w from app.branch_staff_with(p_tenant_id, p_branch_id, 'jobs.view_queue') w)
      or exists (select 1 from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                 where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner');
$$;
revoke all on function app.in_charge_can_act(uuid, uuid, uuid) from public, anon, authenticated;

create function app.in_charge_may(p_branch_id uuid, p_what text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return exists (
    select 1 from public.branches b
    where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id and b.is_active and b.parent_branch_id is not null
      and b.in_charge_staff_id = app.current_staff_id() and app.in_charge_can_act(b.tenant_id, b.in_charge_staff_id, b.id)
      and case p_what when 'cancel' then b.is_in_charge_cancel_approver
                      when 'completed' then b.is_in_charge_completed_editor else false end);
end;
$$;
revoke all on function app.in_charge_may(uuid, text) from public, anon;
grant execute on function app.in_charge_may(uuid, text) to authenticated;

-- One rule for who decides a waiting cancellation, for the door and for the button.
create function app.may_decide_cancellation(p_branch_id uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return coalesce(app.has_permission('jobs.approve_cancellation') and app.can_see_branch_for(p_branch_id, 'jobs'), false)
      or app.in_charge_may(p_branch_id, 'cancel');
end;
$$;
revoke all on function app.may_decide_cancellation(uuid) from public, anon;

-- Who hears that a cancellation waits: the approvers of that location and its person in charge.
create function app.cancellation_deciders(p_tenant_id uuid, p_branch_id uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select w from app.branch_staff_with(p_tenant_id, p_branch_id, 'jobs.approve_cancellation') w
  union
  select sp.id
  from public.branches b
  join public.staff_profiles sp on sp.tenant_id = b.tenant_id and sp.id = b.in_charge_staff_id and sp.status = 'active'
  where b.tenant_id = p_tenant_id and b.id = p_branch_id and b.parent_branch_id is not null and b.is_in_charge_cancel_approver
    and app.in_charge_can_act(p_tenant_id, sp.id, p_branch_id);
$$;
revoke all on function app.cancellation_deciders(uuid, uuid) from public, anon, authenticated;

-- Asked wherever the person or a switch changes, also when the manager of the main location names someone.
create function app.tg_branches_in_charge() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.parent_branch_id is not null and new.in_charge_staff_id is not null
     and (new.is_in_charge_cancel_approver or new.is_in_charge_completed_editor)
     and (tg_op = 'INSERT' or new.in_charge_staff_id is distinct from old.in_charge_staff_id
          or new.is_in_charge_cancel_approver and not old.is_in_charge_cancel_approver
          or new.is_in_charge_completed_editor and not old.is_in_charge_completed_editor)
     and not app.in_charge_can_act(new.tenant_id, new.in_charge_staff_id, new.id) then
    perform app.admin_fail('in_charge_not_here', 'The in-charge does not work at this branch, or may not see its orders.');
  end if;
  return new;
end;
$$;
revoke all on function app.tg_branches_in_charge() from public, anon, authenticated;
create trigger branches_in_charge before insert or update of in_charge_staff_id, is_in_charge_cancel_approver, is_in_charge_completed_editor
  on public.branches for each row execute function app.tg_branches_in_charge();

select pg_temp.change_function('public.decide_cancellation(uuid, boolean, text)',
  'if not app.has_permission(''jobs.approve_cancellation'') or not app.can_see_branch_for(v_job.branch_id, ''jobs'') then',
  'if not app.may_decide_cancellation(v_job.branch_id) then');
select pg_temp.change_function('public.decide_cancellation(uuid, boolean, text)',
  '  if p_approve then',
  '  if p_approve and v_job.cancel_requested_by is not distinct from v_caller.staff_id then
    perform app.jobs_fail(''own_request'', ''Someone else approves the cancellation you asked for.'', ''42501'');
  end if;
  if p_approve then');
select pg_temp.change_function('app.jobs_cancel_core(uuid, text, text, uuid, boolean)',
  'from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, ''jobs.approve_cancellation'') w',
  'from app.cancellation_deciders(v_job.tenant_id, v_job.branch_id) w');

select pg_temp.change_function('app.jobs_can_edit(public.jobs)',
  'return app.has_permission(''jobs.edit_completed'')
     and app.can_see_branch_for(p_job.branch_id, ''jobs'')',
  'return (coalesce(app.has_permission(''jobs.edit_completed'') and app.can_see_branch_for(p_job.branch_id, ''jobs''), false)
          or app.in_charge_may(p_job.branch_id, ''completed''))');
-- The shares of a team are pay, not the order: they stay with the people the role gives them to.
select pg_temp.change_function('app.earnings_may_set_shares(public.jobs)',
  'return coalesce(app.jobs_can_edit(p_job), false);',
  'return coalesce(app.jobs_can_edit(p_job) and (app.is_owner() or app.has_permission(''jobs.edit_completed'')), false);');

-- The order page asks the same rule for its button.
select pg_temp.change_function('public.job_extras(uuid, boolean)',
  '''is_customer_paying_delivery'',',
  '''may_decide_cancellation'', v_job.cancel_requested_at is not null and v_job.cancelled_at is null
                               and app.may_decide_cancellation(v_job.branch_id),
    ''is_own_cancel_request'', v_job.cancel_requested_by is not distinct from app.current_staff_id(),
    ''is_customer_paying_delivery'',');

-- All files may run in one session: the helpers of this file end with it.
drop function pg_temp.change_function(regprocedure, text, text, integer);
