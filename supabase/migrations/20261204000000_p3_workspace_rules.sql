-- Workspace payment stage and workspace rules (DL-1900 to DL-1909; DL-1908 and DL-1909 from the review). Tier C: schema, permissions
-- (Owner-only rules) and money (the stage at which payment is collected). Cards TC-P3M40-01..05.
--
-- Ibrahim (1 Dec 2026): "tenant should be able to add new workspace. workspace type is Product
-- Delivery or Service Delivery. and can add pipelines inside it. payment collection at which stage.
-- set rules for each workspace". He chose one pipeline per workspace (DL-1900): the pipeline is the
-- workspace's own ordered stages, which already exist (workspace_stages). This file adds only what
-- was missing, on the workspace row, each one defaulting to today's behaviour:
--
--   1. payment_collect_stage_id (DL-1901): the stage at which the payment is collected. Null means
--      "at Completed", which is how every workspace works today. When set, an order cannot move to
--      any stage after it while money is still owed (no invoice entered, or a balance due). Pay
--      Later counts as paid: it is a payment mode that clears the balance. Checked by a trigger on
--      jobs, so every screen, phone, offline replay and later module is covered, as for order uploads.
--   2. completion_rule (DL-1902): "Only the assigned field person may complete" per workspace:
--      'company' (follow the company switch, the default), 'assigned_only' or 'anyone_allowed'.
--      Every place that read the company switch now reads app.workspace_assigned_only().
--   3. is_field_payment_allowed (DL-1903): off means payment in this workspace is taken at the
--      desk only. Field cash and external driver cash are refused. A restriction on top of the role
--      permission "Record payments" (DL-013 stands); it never gives anyone more.
--   4. pending_auto_cancel_at (DL-1904): the daily auto-cancel time of pending leads for this
--      workspace. Null means the company time (DL-011).
--
-- Only the Owner changes 1 to 4 (DL-1905), as for the company job rules: checked here in the database
-- and again by the settings server. Existing workspaces keep exactly today's behaviour.

-- ---------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------

alter table public.workspaces
  add column payment_collect_stage_id uuid,
  add column completion_rule          text not null default 'company'
    check (completion_rule in ('company', 'assigned_only', 'anyone_allowed')),
  add column is_field_payment_allowed boolean not null default true,
  add column pending_auto_cancel_at   time;

-- The stage must be one of this workspace's own stages (and of the same company).
alter table public.workspaces
  add constraint workspaces_payment_collect_stage_fkey
  foreign key (tenant_id, id, payment_collect_stage_id)
  references public.workspace_stages (tenant_id, workspace_id, id) on delete restrict;

create index workspaces_payment_collect_stage_idx
  on public.workspaces (tenant_id, id, payment_collect_stage_id);

comment on column public.workspaces.payment_collect_stage_id is
  'Stage at which the payment is collected. Orders cannot move past it while money is owed (Pay Later counts as paid). Null = at Completed (DL-1901).';
comment on column public.workspaces.completion_rule is
  'Who may complete orders here: company (follow the company switch), assigned_only, anyone_allowed (DL-1902).';
comment on column public.workspaces.is_field_payment_allowed is
  'Off: payment in this workspace is taken at the desk only; field and external driver cash are refused (DL-1903).';
comment on column public.workspaces.pending_auto_cancel_at is
  'Daily auto-cancel time of pending leads in this workspace (company time zone). Null = the company time (DL-1904).';

-- ---------------------------------------------------------------------------
-- 2. Small readers used by the money, jobs and field functions
-- ---------------------------------------------------------------------------

-- DL-1902: the workspace's choice, else the company switch. Never null.
create or replace function app.workspace_assigned_only(p_tenant_id uuid, p_workspace_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
           (select case w.completion_rule when 'assigned_only' then true
                                          when 'anyone_allowed' then false end
            from public.workspaces w where w.tenant_id = p_tenant_id and w.id = p_workspace_id),
           (select ts.is_completion_assigned_only from public.tenant_settings ts where ts.tenant_id = p_tenant_id),
           false)
$$;

-- DL-1903: may field staff (and external drivers) hold payment in this workspace? Never null.
create or replace function app.workspace_field_payment_allowed(p_tenant_id uuid, p_workspace_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select w.is_field_payment_allowed from public.workspaces w
                   where w.tenant_id = p_tenant_id and w.id = p_workspace_id), true)
$$;

-- DL-1901: the stage payment is collected at, for screens ({id, name}); null = at Completed.
create or replace function app.workspace_payment_stage_json(p_tenant_id uuid, p_workspace_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('id', s.id, 'name', s.name)
  from public.workspaces w
  join public.workspace_stages s on s.tenant_id = w.tenant_id and s.workspace_id = w.id and s.id = w.payment_collect_stage_id
  where w.tenant_id = p_tenant_id and w.id = p_workspace_id and not s.is_hidden and s.tag <> 'completed'
$$;

-- DL-1904: the latest auto-cancel moment that has passed, with the workspace's own time if it has one.
create or replace function app.last_auto_cancel_moment_ws(p_tenant_id uuid, p_workspace_id uuid,
                                                          p_now timestamptz default now()) returns timestamptz
language sql stable
set search_path = ''
as $$
  select case
           when ((p_now at time zone ts.time_zone)::date + x.at) at time zone ts.time_zone <= p_now
             then ((p_now at time zone ts.time_zone)::date + x.at) at time zone ts.time_zone
           else (((p_now at time zone ts.time_zone)::date - 1) + x.at) at time zone ts.time_zone
         end
  from public.tenant_settings ts
  cross join lateral (
    select coalesce((select w.pending_auto_cancel_at from public.workspaces w
                     where w.tenant_id = p_tenant_id and w.id = p_workspace_id),
                    ts.pending_auto_cancel_at) as at) x
  where ts.tenant_id = p_tenant_id
$$;

comment on function app.last_auto_cancel_moment_ws(uuid, uuid, timestamptz) is
  'The latest daily auto-cancel time that has passed at p_now: the workspace time if set, else the company time (DL-1904).';

-- ---------------------------------------------------------------------------
-- 3. The payment stage rule on every stage change of an order (DL-1901)
-- ---------------------------------------------------------------------------

-- True when moving the order to a stage placed at p_to_sort would pass the workspace's payment
-- stage while money is still owed (no invoice and no "No invoice", or a balance due).
create or replace function app.payment_stage_blocks(p_job public.jobs, p_to_sort integer) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_sort integer;
begin
  select s.sort_order into v_sort
  from public.workspaces w
  join public.workspace_stages s on s.tenant_id = w.tenant_id and s.workspace_id = w.id and s.id = w.payment_collect_stage_id
  where w.tenant_id = p_job.tenant_id and w.id = p_job.workspace_id and not s.is_hidden;
  if v_sort is null or p_to_sort <= v_sort then
    return false;
  end if;
  return cardinality(app.job_money_blockers(p_job.id)) > 0;
end;
$$;

-- Same shape as the order upload rule: moves to New, On hold and Cancelled, and moves back, are
-- never blocked; a move out of On hold counts as forward whatever its place.
create or replace function app.tg_jobs_payment_stage_required() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_to   public.workspace_stages;
  v_from public.workspace_stages;
begin
  if new.stage_id is null or new.stage_id is not distinct from old.stage_id then
    return new;
  end if;
  select * into v_to from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_to.tag in ('cancelled', 'on_hold', 'new') then
    return new;
  end if;
  select * into v_from from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
  if v_from.id is not null and v_from.tag <> 'on_hold' and v_to.sort_order <= v_from.sort_order then
    return new;
  end if;
  if app.payment_stage_blocks(new, v_to.sort_order) then
    perform app.jobs_fail('payment_due', 'Collect the payment (or use Pay Later) before moving this order on.');
  end if;
  return new;
end;
$$;

create trigger jobs_payment_stage_required before update of stage_id on public.jobs
  for each row execute function app.tg_jobs_payment_stage_required();

-- ---------------------------------------------------------------------------
-- 4. Guards on the workspace row (DL-1905) and on its stages
-- ---------------------------------------------------------------------------

-- Not security definer: app.is_untrusted() must see the person's own role (as the other guards do).
create or replace function app.tg_workspaces_rules_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_stage public.workspace_stages;
begin
  -- Only the Owner changes the payment and job rules of a workspace (as for the company job rules).
  if app.is_untrusted() and not coalesce(app.is_owner() or app.is_super_admin(), false) then
    if (tg_op = 'INSERT' and (new.payment_collect_stage_id is not null or new.completion_rule <> 'company'
                              or not new.is_field_payment_allowed or new.pending_auto_cancel_at is not null))
       or (tg_op = 'UPDATE' and (new.payment_collect_stage_id is distinct from old.payment_collect_stage_id
                                 or new.completion_rule is distinct from old.completion_rule
                                 or new.is_field_payment_allowed is distinct from old.is_field_payment_allowed
                                 or new.pending_auto_cancel_at is distinct from old.pending_auto_cancel_at)) then
      raise exception 'Only the Owner can change the payment and job rules of a workspace.' using errcode = '42501';
    end if;
  end if;
  -- The payment stage is a working stage orders really pass through: not New, Verification, On hold
  -- or Cancelled, and not hidden. (Completed is allowed and means the same as "not set".)
  if new.payment_collect_stage_id is not null
     and (tg_op = 'INSERT' or new.payment_collect_stage_id is distinct from old.payment_collect_stage_id) then
    select * into v_stage from public.workspace_stages s
    where s.tenant_id = new.tenant_id and s.workspace_id = new.id and s.id = new.payment_collect_stage_id;
    if v_stage.id is null or v_stage.is_hidden or v_stage.tag not in ('ready', 'dispatched', 'in_progress', 'completed') then
      raise exception 'Choose a working stage of this workspace for payment.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger workspaces_rules_guard before insert or update on public.workspaces
  for each row execute function app.tg_workspaces_rules_guard();

-- A stage where payment is collected cannot be hidden: choose another payment stage first.
create or replace function app.tg_workspace_stages_payment_stage() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.is_hidden and not old.is_hidden and exists (
       select 1 from public.workspaces w
       where w.tenant_id = new.tenant_id and w.id = new.workspace_id and w.payment_collect_stage_id = new.id) then
    raise exception 'Payment is collected at this stage. Choose another payment stage first.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger workspace_stages_payment_stage before update of is_hidden on public.workspace_stages
  for each row execute function app.tg_workspace_stages_payment_stage();

-- Review B1 and B2 (DL-1908): changing the pipeline must not quietly loosen the Owner's payment
-- stage. For anyone but the Owner (or Super admin), no shown stage may newly come to sit before the
-- payment stage: not by re-ordering across it, not by adding a stage in front of it, and not by
-- showing a hidden stage that sits in front of it. Making the rule stricter (moving a stage from
-- before to after payment, hiding a stage) and re-ordering on one side stay open to Manage settings.
-- Checked once per statement (the screen's re-order changes every own stage in one statement),
-- comparing the shown stages before the payment stage before and after the statement. Not security
-- definer, so app.is_untrusted() sees the person.
create or replace function app.payment_order_loosened(p_old jsonb) returns boolean
language plpgsql stable
set search_path = ''
as $$
-- p_old: the statement's changed rows as they were ({id: {sort, hidden}}); rows missing from it
-- are unchanged, and a row of the table that is not in it and was inserted is in p_old as null.
begin
  return exists (
    with ws as (
      select w.id as workspace_id, w.payment_collect_stage_id as pay_id
      from public.workspaces w
      join public.workspace_stages ps on ps.tenant_id = w.tenant_id and ps.id = w.payment_collect_stage_id
      where ps.tag <> 'completed'
        and w.id in (select s.workspace_id from public.workspace_stages s where p_old ? s.id::text)
    ),
    st as (
      select s.workspace_id, s.id,
             p_old ? s.id::text and p_old -> s.id::text = 'null'::jsonb as is_new,
             coalesce((p_old -> s.id::text ->> 'sort')::integer, s.sort_order) as old_sort,
             coalesce((p_old -> s.id::text ->> 'hidden')::boolean, s.is_hidden) as old_hidden,
             s.sort_order as new_sort, s.is_hidden as new_hidden
      from public.workspace_stages s
      join ws on ws.workspace_id = s.workspace_id
    )
    select 1
    from st
    join ws on ws.workspace_id = st.workspace_id
    join st p on p.id = ws.pay_id
    where st.id <> ws.pay_id
      -- One rule everywhere (DL-1910): a stage is after payment only when its sort_order is
      -- strictly greater, so a stage sharing the payment stage's number counts as before it.
      and not st.new_hidden and st.new_sort <= p.new_sort
      and (st.is_new or st.old_hidden or st.old_sort > p.old_sort)
  );
end;
$$;

create or replace function app.tg_workspace_stages_payment_order() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_old jsonb;
begin
  if not app.is_untrusted() or coalesce(app.is_owner() or app.is_super_admin(), false) then
    return null;
  end if;
  if tg_op = 'INSERT' then
    select coalesce(jsonb_object_agg(n.id::text, null::jsonb), '{}') into v_old from new_rows n;
  else
    select coalesce(jsonb_object_agg(o.id::text, jsonb_build_object('sort', o.sort_order, 'hidden', o.is_hidden)), '{}')
    into v_old from old_rows o;
  end if;
  if app.payment_order_loosened(v_old) then
    raise exception 'Only the Owner can put a stage before the stage where payment is collected.' using errcode = '42501';
  end if;
  return null;
end;
$$;

create trigger workspace_stages_payment_order after update on public.workspace_stages
  referencing old table as old_rows new table as new_rows
  for each statement execute function app.tg_workspace_stages_payment_order();
create trigger workspace_stages_payment_order_insert after insert on public.workspace_stages
  referencing new table as new_rows
  for each statement execute function app.tg_workspace_stages_payment_order();

-- ---------------------------------------------------------------------------
-- 5. Functions that read "only the assigned field person", the field cash rule and the
--    auto-cancel time: same bodies as their last definitions, with only the marked lines changed.
-- ---------------------------------------------------------------------------

-- public.move_job_stage: last defined in 20261123000600_p1_jobs_review_fixes.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902).
create or replace function public.move_job_stage(p_job_id uuid, p_to_stage_id uuid,
                                                 p_reason_text text default null) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_job       public.jobs;
  v_from      public.workspace_stages;
  v_to        public.workspace_stages;
  v_verif     public.workspace_stages;
  v_prev      uuid;
  v_scope     text := coalesce(app.permission_scope('jobs.move_stage'), 'none');
  v_own       boolean;
  v_assigned  boolean;
  v_blockers  text[];
  v_only_assigned boolean;
  v_has_field boolean;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  v_own := v_job.id = any (app.my_job_ids());
  v_assigned := app.is_assigned_to_job(v_job.id);

  if v_job.is_pending_lead then
    perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancel_requested_at is not null then
    perform app.jobs_fail('cancel_pending', 'A cancellation is waiting for approval.');
  end if;

  v_from := app.jobs_stage(v_job.tenant_id, v_job.stage_id);
  select * into v_to from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.id = p_to_stage_id;
  if v_to.id is null or v_to.is_hidden or v_to.id = v_from.id then
    perform app.jobs_fail('stage_invalid', 'Choose another stage of this workspace.');
  end if;
  if v_to.tag = 'cancelled' then
    perform app.jobs_fail('use_cancel', 'Use Cancel to cancel a job.');
  end if;

  if v_to.sort_order < v_from.sort_order then
    -- Back one step only, by the branch manager or the Owner (Phase 1 section 5.2).
    select s.id into v_prev from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and not s.is_hidden
      and s.sort_order < v_from.sort_order
    order by s.sort_order desc limit 1;
    if v_prev is distinct from v_to.id then
      perform app.jobs_fail('back_one_step', 'A job can go back one stage at a time.');
    end if;
    if not (app.is_owner() or app.manages_branch(v_job.branch_id)) then
      perform app.jobs_fail('not_allowed', 'Only the branch manager or the Owner can move a job back.', '42501');
    end if;
  else
    -- Forward: the Verification stage cannot be skipped.
    select * into v_verif from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'verification' and not s.is_hidden;
    if v_verif.id is not null and v_from.sort_order < v_verif.sort_order and v_to.sort_order > v_verif.sort_order then
      perform app.jobs_fail('verification_required', 'This job must pass Verification first.');
    end if;
    if v_from.tag = 'verification' then
      if not app.has_permission('jobs.approve_verification') then
        perform app.jobs_fail('not_allowed', 'Only a verifier, branch manager or Owner can move past Verification.', '42501');
      end if;
      if v_job.verification_decision is distinct from 'approved' then
        perform app.jobs_fail('verification_not_approved', 'Approve the verification first.');
      end if;
    end if;
    if app.job_missing_fields(v_job.id, v_to.id) > 0 then
      perform app.jobs_fail('fields_missing', 'Fill the required fields of this job first.');
    end if;

    if v_to.tag = 'completed' then
      -- DL-012: when the company says so, only the assigned on-field person (or the driver)
      -- completes. DL-075: a job with nobody on it (an external driver, a service at the branch,
      -- never dispatched) falls back to the switch-off rule, so it can always be completed.
      v_only_assigned := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
      v_has_field := v_job.driver_staff_id is not null
                     or exists (select 1 from public.job_assignments a
                                where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id
                                  and a.assignment_role = 'assigned' and a.removed_at is null);
      if v_only_assigned and v_has_field then
        if not v_assigned then
          perform app.jobs_fail('assigned_only', 'Only the assigned field person can complete this job.', '42501');
        end if;
      elsif not (v_assigned or v_scope = 'full' or app.permission_scope('money.record_payment') is not distinct from 'full') then
        perform app.jobs_fail('not_allowed', 'You cannot complete this job.', '42501');
      end if;
      v_blockers := app.job_completion_blockers(v_job.id);
      if cardinality(v_blockers) > 0 then
        perform app.jobs_fail(array_to_string(v_blockers, ','), 'This job is not ready to be completed.');
      end if;
    elsif v_to.tag = 'in_progress' then
      -- "Start job" is tapped by the assigned staff (Phase 1 section 7.6).
      if not v_assigned then
        perform app.jobs_fail('assigned_only', 'Only the assigned staff can start this job.', '42501');
      end if;
    elsif v_from.tag <> 'verification' then
      if not (v_scope = 'full' or (v_scope = 'own' and v_own)) then
        perform app.jobs_fail('not_allowed', 'You cannot move this job.', '42501');
      end if;
    end if;

    if v_to.tag = 'dispatched' then
      if not app.has_permission('jobs.dispatch') then
        perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
      end if;
      if v_job.transport_option_id is null
         or not (v_job.external_driver_id is not null
                 or exists (select 1 from public.job_assignments a
                            where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id
                              and a.assignment_role = 'assigned' and a.removed_at is null)) then
        perform app.jobs_fail('dispatch_incomplete', 'Choose the staff (or external driver) and the transport first.');
      end if;
    end if;
  end if;

  if v_to.tag = 'on_hold' and nullif(btrim(p_reason_text), '') is null then
    perform app.jobs_fail('reason_required', 'Give a reason.');
  end if;

  update public.jobs
  set stage_id = v_to.id,
      stage_changed_at = now(),
      -- Moving back from Dispatched clears it, so the next dispatch records its own time and person.
      dispatched_at = case when v_to.tag = 'dispatched' then coalesce(dispatched_at, now())
                           when v_from.tag = 'dispatched' and v_to.sort_order < v_from.sort_order then null
                           else dispatched_at end,
      dispatched_by = case when v_to.tag = 'dispatched' then coalesce(dispatched_by, v_caller.staff_id)
                           when v_from.tag = 'dispatched' and v_to.sort_order < v_from.sort_order then null
                           else dispatched_by end,
      started_at = case when v_to.tag = 'in_progress' then coalesce(started_at, now()) else started_at end,
      completed_at = case when v_to.tag = 'completed' then now() end,
      completed_by = case when v_to.tag = 'completed' then v_caller.staff_id end,
      -- Leaving Verification backwards clears the decision, so it is taken again.
      verification_decision = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verification_decision end,
      verification_note = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verification_note end,
      verified_by = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verified_by end,
      verified_at = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verified_at end
  where id = v_job.id;
  perform app.jobs_history(v_job, 'moved', v_from.id, v_to.id, null, p_reason_text);

  -- "Verification needed" (Phase 1 section 7.10): verifiers of the branch.
  if v_to.tag = 'verification' then
    perform app.notify(v_job.tenant_id, w, 'jobs.verification_needed', jsonb_build_object('job_number', v_job.job_number),
                       'jobs', v_job.id, '/jobs/' || v_job.id)
    from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, 'jobs.approve_verification') w
    where w <> v_caller.staff_id;
  end if;
end;
$$;

-- app.field_can_complete: last defined in 20261123010100_p1_field_functions.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902).
create or replace function app.field_can_complete(p_job public.jobs) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_only_assigned boolean;
begin
  v_only_assigned := app.workspace_assigned_only(p_job.tenant_id, p_job.workspace_id);
  if v_only_assigned then
    return app.is_assigned_to_job(p_job.id);
  end if;
  return app.is_assigned_to_job(p_job.id)
      or app.permission_scope('jobs.move_stage') is not distinct from 'full'
      or app.permission_scope('money.record_payment') is not distinct from 'full';
end;
$$;

-- public.money_job_panel: last defined in 20261124900300_p2_pay_later_reads.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902).
create or replace function public.money_job_panel(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_bill    uuid;
  v_totals  record;
  v_me      uuid := app.current_staff_id();
  v_only    boolean;
  v_manager boolean;
  v_pl      jsonb;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, v_bill);
  v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
  v_only := coalesce(v_only, false);
  v_manager := coalesce(app.is_owner() or app.manages_branch(v_job.branch_id), false);
  -- Pay Later at the final payment (DL-701): what this job's customer owes, their limit and what
  -- is still available, so the screen can warn before the database refuses. Only when the company
  -- has Pay Later on and the job has a customer.
  select case when coalesce(ts.is_pay_later_on, false) and v_job.customer_id is not null then
           jsonb_build_object('balance', coalesce(w.pay_later_balance_amount, 0),
                              'limit', coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount),
                              'available', greatest(coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount)
                                                    - coalesce(w.pay_later_balance_amount, 0), 0),
                              'may_override', coalesce(app.has_permission('money.set_pay_later_limits')
                                                       and app.can_see_branch(v_job.branch_id), false))
         end
    into v_pl
  from public.tenant_settings ts
  left join public.wallets w on w.tenant_id = ts.tenant_id and w.customer_id = v_job.customer_id
  where ts.tenant_id = v_job.tenant_id;
  return jsonb_build_object(
    'job_id', v_job.id,
    'bill_id', v_bill,
    'is_trip', v_job.trip_id is not null,
    'job_status', case when v_job.cancelled_at is not null then 'cancelled'
                       when v_job.completed_at is not null then 'completed'
                       when v_job.is_pending_lead then 'pending_lead' else 'open' end,
    'totals', jsonb_build_object('invoice', v_totals.invoice_amount, 'delivery_fee', v_totals.delivery_fee_amount,
                                 'grand_total', v_totals.grand_total_amount, 'paid', v_totals.paid_amount,
                                 'balance_due', v_totals.balance_due_amount),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'workspace_id', j.workspace_id,
                                                          'workspace_name', w.display_name,
                                                          'is_cancelled', j.cancelled_at is not null,
                                                          'is_completed', j.completed_at is not null)
                                       order by j.job_number)
                      from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
                      where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)), '[]'),
    'invoice_rows', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'job_id', r.job_id, 'kind', r.row_kind,
                                                                  'invoice_number', r.invoice_number, 'amount', r.amount,
                                                                  'corrects_row_id', r.corrects_row_id, 'reason', r.reason,
                                                                  'created_at', r.created_at, 'created_by_name', s.full_name)
                                               order by r.created_at, r.id)
                              from public.invoice_rows r
                              left join public.staff_profiles s on s.tenant_id = r.tenant_id and s.id = r.created_by
                              where r.tenant_id = v_job.tenant_id and r.bill_id = v_bill), '[]'),
    'delivery_fee', (select jsonb_build_object('is_customer_paying', f.is_customer_paying, 'amount', f.amount,
                                               'created_at', f.created_at)
                     from public.delivery_fees f where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill
                     order by f.created_at desc, f.id desc limit 1),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'job_id', p.job_id, 'kind', p.kind,
                                                              'mode_id', p.payment_mode_id, 'mode_name', m.name,
                                                              'is_cash_like', p.is_cash_like, 'amount', p.amount,
                                                              'signed_amount', p.signed_amount, 'reference', p.reference,
                                                              'collected_by_name', coalesce(cs.full_name, d.name),
                                                              'is_driver', p.collected_by_external_driver_id is not null,
                                                              'is_desk', p.is_desk_collection,
                                                              'corrects_payment_id', p.corrects_payment_id,
                                                              'reason', p.reason, 'business_date', p.business_date,
                                                              'created_at', p.created_at, 'created_by_name', cb.full_name)
                                           order by p.created_at, p.id)
                          from public.payments p
                          join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                          left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                          left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                          left join public.staff_profiles cb on cb.tenant_id = p.tenant_id and cb.id = p.created_by
                          where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                            and app.money_is_bill_payment(p)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like,
                                                           'base_key', m.base_key) order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'is_me', s.id = v_me, 'on_job', true) order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'me', jsonb_build_object('staff_id', v_me, 'on_job', v_me = any (app.money_job_team(v_job))),
    -- For the branch manager's "Allow a driver above the cash limit" step (review of PR 15, S4):
    -- the company limit, the branch's external drivers with the cash they hold, and the overrides
    -- already recorded for this bill.
    'driver_limit', case when v_manager then jsonb_build_object(
      'limit', app.money_driver_limit(v_job.tenant_id),
      'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'pending', x.pending,
                                                               'is_over_limit', x.pending > app.money_driver_limit(v_job.tenant_id))
                                            order by d.name)
                           from public.external_drivers d
                           cross join lateral (select app.money_driver_cash(v_job.tenant_id, d.id) as pending) x
                           where d.tenant_id = v_job.tenant_id and d.is_active
                             and exists (select 1 from public.external_driver_branches eb
                                         where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                           and eb.branch_id = v_job.branch_id)), '[]'),
      'overrides', coalesce((select jsonb_agg(jsonb_build_object('driver_name', d.name, 'reason', o.reason,
                                                                 'by', s.full_name, 'at', o.created_at)
                                              order by o.created_at)
                             from public.cash_limit_overrides o
                             join public.jobs oj on oj.tenant_id = o.tenant_id and oj.id = o.job_id
                             join public.external_drivers d on d.tenant_id = o.tenant_id and d.id = o.external_driver_id
                             left join public.staff_profiles s on s.tenant_id = o.tenant_id and s.id = o.created_by
                             where o.tenant_id = v_job.tenant_id and coalesce(oj.trip_id, oj.id) = v_bill), '[]'))
    end,
    'pay_later', v_pl,
    'can', jsonb_build_object(
      'record', app.money_may_record(v_job),
      'correct', app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id),
      'final', app.money_may_record(v_job)
               and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
               -- DL-1903 (review N1): a desk-only workspace does not offer collecting to its field people.
               and not (app.field_on_team(v_job) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      -- DL-098: the same rule for an advance.
      'advance', app.money_may_record(v_job)
                 and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
                 and not (app.field_on_team(v_job) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      'override_driver_limit', v_manager and v_job.completed_at is null and v_job.cancelled_at is null,
      'edit_number', case when v_job.completed_at is null then app.money_may_record(v_job) and v_job.cancelled_at is null
                          else app.jobs_can_edit(v_job) end)
  );
end;
$$;

-- public.set_job_dispatch: last defined in 20261123000700_p1_jobs_followups.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902).
create or replace function public.set_job_dispatch(p_job_id uuid, p_dispatch jsonb) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller     record;
  v_job        public.jobs;
  v_target     public.jobs;
  v_ws         public.workspaces;
  v_assigned   uuid := nullif(p_dispatch ->> 'assigned_staff_id', '')::uuid;
  v_lead       uuid := nullif(p_dispatch ->> 'lead_worker_id', '')::uuid;
  v_transport  public.transport_options;
  v_vehicle    uuid := nullif(p_dispatch ->> 'vehicle_id', '')::uuid;
  v_driver     uuid := nullif(p_dispatch ->> 'driver_staff_id', '')::uuid;
  v_external   uuid := nullif(p_dispatch ->> 'external_driver_id', '')::uuid;
  v_team       uuid[];
  v_member     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.dispatch') or not app.can_see_branch(v_job.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null or v_job.is_pending_lead then
    perform app.jobs_fail('job_ended', 'This job cannot be dispatched now.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_team
  from jsonb_array_elements_text(coalesce(p_dispatch -> 'accompanying_staff_ids', '[]')) x;
  v_team := array_remove(v_team, v_assigned);

  select * into v_transport from public.transport_options t
  where t.tenant_id = v_job.tenant_id and t.id = nullif(p_dispatch ->> 'transport_option_id', '')::uuid and t.is_active;
  if v_transport.id is null then
    perform app.jobs_fail('transport_required', 'Choose the transport.');
  end if;
  if v_transport.is_external then
    if v_external is null or not exists (select 1 from public.external_drivers d
                                         where d.tenant_id = v_job.tenant_id and d.id = v_external and d.is_active) then
      perform app.jobs_fail('external_driver_required', 'Choose the external driver.');
    end if;
  else
    v_external := null;
    if v_assigned is null then
      perform app.jobs_fail('staff_required', 'Choose the assigned staff.');
    end if;
  end if;
  if v_transport.needs_driver then
    if v_vehicle is null or v_driver is null
       or not exists (select 1 from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_vehicle and v.is_active)
       or not exists (select 1 from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                      where sp.tenant_id = v_job.tenant_id and sp.id = v_driver and sp.status = 'active' and r.is_driver) then
      perform app.jobs_fail('driver_required', 'Choose the vehicle and a driver.');
    end if;
  else
    v_vehicle := null;
    v_driver := null;
  end if;

  -- Staff must be active staff of the job's branch.
  foreach v_member in array (case when v_assigned is null then v_team else v_team || v_assigned end) loop
    if not exists (select 1 from public.staff_profiles sp
                   join public.staff_branches sb on sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                   where sp.tenant_id = v_job.tenant_id and sp.id = v_member and sp.status = 'active'
                     and sb.branch_id = v_job.branch_id and sb.is_active) then
      perform app.jobs_fail('staff_invalid', 'Choose active staff of this branch.');
    end if;
  end loop;

  for v_target in
    select j.* from public.jobs j
    where j.tenant_id = v_job.tenant_id
      and (j.id = v_job.id or (v_job.trip_id is not null and j.trip_id = v_job.trip_id))
      and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    for update
  loop
    select * into v_ws from public.workspaces w where w.tenant_id = v_target.tenant_id and w.id = v_target.workspace_id;
    -- R1 (DL-075): with "Only the assigned field person" on, a job already Dispatched or further
    -- keeps someone on it (assigned staff or a driver).
    if v_assigned is null and v_driver is null
       and app.workspace_assigned_only(v_target.tenant_id, v_target.workspace_id)
       and exists (select 1 from public.workspace_stages s
                   join public.workspace_stages d on d.tenant_id = s.tenant_id and d.workspace_id = s.workspace_id
                                                 and d.tag = 'dispatched'
                   where s.tenant_id = v_target.tenant_id and s.id = v_target.stage_id and s.sort_order >= d.sort_order) then
      perform app.jobs_fail('field_person_required', 'This job is on its way: hand it to another field person, not only an external driver.');
    end if;
    if cardinality(v_team) > 0 and not v_ws.is_team_allowed then
      perform app.jobs_fail('team_not_allowed', 'This workspace does not allow accompanying staff.');
    end if;
    if v_lead is not null and (not v_ws.is_lead_worker_used or not (v_lead = v_assigned or v_lead = any (v_team))) then
      perform app.jobs_fail('lead_invalid', 'The lead worker must be one of the team.');
    end if;

    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null
      and not ((a.assignment_role = 'assigned' and a.staff_id is not distinct from v_assigned)
               or (a.assignment_role = 'accompanying' and a.staff_id = any (v_team)));
    if v_assigned is not null then
      insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
      values (v_target.tenant_id, v_target.id, v_assigned, 'assigned', v_caller.staff_id)
      on conflict do nothing;
    end if;
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    select v_target.tenant_id, v_target.id, m, 'accompanying', v_caller.staff_id from unnest(v_team) m
    on conflict do nothing;
    update public.job_assignments a set is_lead_worker = (a.staff_id = v_lead and v_ws.is_lead_worker_used)
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null;

    update public.jobs set transport_option_id = v_transport.id, vehicle_id = v_vehicle,
                           driver_staff_id = v_driver, external_driver_id = v_external
    where tenant_id = v_target.tenant_id and id = v_target.id;

    perform app.notify(v_target.tenant_id, m, 'jobs.job_assigned', jsonb_build_object('job_number', v_target.job_number),
                       'jobs', v_target.id, '/field')
    from unnest(case when v_assigned is null then v_team else v_team || v_assigned end) m
    where m <> v_caller.staff_id;
  end loop;
end;
$$;

-- public.money_job_payment: last defined in 20261127000100_p2_payment_timing_actions.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902). Also says whether field staff may collect (DL-1903) and at which stage payment is collected (DL-1901).
create or replace function public.money_job_payment(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_default boolean;
  v_type    text;
  v_totals  record;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select w.is_advance_payment_default, w.workspace_type into v_default, v_type
  from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));
  return jsonb_build_object(
    'job_id', v_job.id,
    'workspace_type', v_type,
    'is_advance', app.money_job_is_advance(v_job),
    'is_advance_default', coalesce(v_default, false),
    'can_choose', app.money_may_choose_payment(v_job)
                  and v_job.completed_at is null and v_job.cancelled_at is null,
    -- With "only the assigned person" on and someone on the job, only that person collects (review N2).
    'can_collect', app.money_may_record(v_job)
                   and not (app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id)
                            and app.money_job_has_field_person(v_job)
                            and not app.is_assigned_to_job(v_job.id))
                   -- DL-1903: a workspace that takes payment at the desk only.
                   and not (app.field_on_team(v_job) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
    'field_payment_allowed', app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id),
    'collect_stage', app.workspace_payment_stage_json(v_job.tenant_id, v_job.workspace_id),
    'needs_invoice', 'invoice_missing' = any (app.job_money_blockers(v_job.id)),
    'balance_due', v_totals.balance_due_amount,
    'paid', v_totals.paid_amount);
end;
$$;

-- app.money_record_payment: last defined in 20261124900200_p2_pay_later_actions.sql. Same body; the "only the assigned field person" switch is now read per workspace (DL-1902). Also refuses field cash where the workspace takes payment at the desk only (DL-1903).
create or replace function app.money_record_payment(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_job       public.jobs;
  v_kind      text := p_args ->> 'kind';
  v_amount    numeric;
  v_totals    record;
  v_collector app.money_collector_t;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_reference text;
  v_prev      jsonb;
  v_only      boolean;
  v_mode      public.payment_modes;
  v_is_pl     boolean;
  v_wallet    public.wallets;
  v_limit     numeric;
  v_override  text;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_kind is null or v_kind not in ('advance', 'final', 'refund') then
    perform app.jobs_fail('value_invalid', 'Choose advance, final or refund.', '22023');
  end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  select * into v_mode from public.payment_modes m
  where m.tenant_id = v_job.tenant_id and m.id = nullif(p_args ->> 'payment_mode_id', '')::uuid;
  v_is_pl := coalesce(v_mode.base_key = 'pay_later', false);
  -- Pay Later is a mode of the final payment only (section 7.2).
  if v_is_pl and v_kind <> 'final' then
    perform app.jobs_fail('pay_later_final_only', 'Pay Later is used only for the final payment.');
  end if;
  v_collector := app.money_collector(v_job, p_args);
  -- DL-1903: a workspace can take payment at the desk only. Then money held by someone on the job
  -- (field cash) or by an external driver is refused; the desk records it as its own.
  -- Loyalty points are not money anyone holds, so they stay allowed (review N2, DL-1909).
  if v_kind in ('advance', 'final') and (v_collector.driver_id is not null or not coalesce(v_collector.is_desk, false))
     and coalesce(v_mode.base_key, '') <> 'loyalty_points'
     and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id) then
    perform app.jobs_fail('field_payment_off', 'In this workspace payment is taken at the desk, not by field staff.', '42501');
  end if;
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));

  if v_kind = 'advance' then
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'An advance is taken before the job is completed.');
    end if;
    if exists (select 1 from public.invoice_rows r where r.tenant_id = v_job.tenant_id
                                                    and r.bill_id = app.money_bill_id(v_job)) then
      if v_totals.balance_due_amount <= 0 then
        perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
      end if;
      if v_amount > v_totals.balance_due_amount then
        perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
      end if;
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take money while someone is on the job.', '42501');
    end if;
  elsif v_kind = 'final' then
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'This job is closed. Use a correction.');
    end if;
    if v_job.is_pending_lead then
      perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
    end if;
    if v_totals.balance_due_amount <= 0 then
      perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
    end if;
    if v_amount > v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take the final payment.', '42501');
    end if;
  else
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason for the refund.');
    end if;
    if v_amount > -v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
    end if;
    if v_collector.staff_id is not null and not v_collector.is_desk then
      perform app.money_lock_holder(v_collector.staff_id);
    end if;
  end if;

  if v_is_pl then
    -- The customer's balance + this amount may not pass their limit, unless a manager (Owner or
    -- "Set Pay Later limits" in this branch) allows it with a reason, which is kept on the charge.
    if v_job.customer_id is null then
      perform app.jobs_fail('pay_later_no_customer', 'Pay Later needs a customer on the job.');
    end if;
    -- A walk-in whose number is still pending may later turn out to be another customer (review B1).
    if v_job.is_number_pending then
      perform app.jobs_fail('pay_later_number_pending', 'Add the customer''s mobile number before Pay Later.');
    end if;
    if not coalesce((select ts.is_pay_later_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id), false) then
      perform app.jobs_fail('pay_later_off', 'Pay Later is switched off for this company.');
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, v_caller.staff_id);
    v_limit := app.pay_later_limit(v_wallet);
    if v_wallet.pay_later_balance_amount + v_amount > v_limit then
      v_override := app.money_text(p_args ->> 'pay_later_override_reason', 300);
      if v_override is null then
        perform app.jobs_fail('pay_later_over_limit', 'This takes the customer above their Pay Later limit.');
      end if;
      if not coalesce(app.has_permission('money.set_pay_later_limits') and app.can_see_branch(v_job.branch_id), false) then
        perform app.jobs_fail('pay_later_override_not_allowed', 'Only a manager can allow Pay Later above the limit.', '42501');
      end if;
    end if;
  end if;

  v_id := app.money_insert_payment(v_job, v_kind, v_mode.id, v_amount, v_reference, v_collector,
                                   null, case when v_kind = 'refund' then v_reason end, v_key);

  if v_is_pl then
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       is_over_limit, override_reason, business_date, request_key, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_wallet.id, v_wallet.customer_id, 'charge', v_amount, v_job.id, v_id,
            v_override is not null, v_override, app.money_open_date(v_job.tenant_id, v_job.branch_id), gen_random_uuid(),
            v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_id);
end;
$$;

-- app.run_pending_lead_auto_cancel: last defined in 20261202000000_p1_cron_lock_safety.sql. Same body; each workspace may have its own auto-cancel time (DL-1904).
create or replace function app.run_pending_lead_auto_cancel(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_id     uuid;
  v_job    public.jobs;
  v_count  integer := 0;
  v_stage  uuid;
begin
  -- Candidates are read without a lock; each one is locked and checked again in its own step.
  for v_id in
    select j.id from public.jobs j
    where j.is_pending_lead and j.cancelled_at is null
      and j.created_at < app.last_auto_cancel_moment_ws(j.tenant_id, j.workspace_id, p_now)
    order by j.tenant_id, j.created_at
  loop
    begin
      select j.* into v_job from public.jobs j
      where j.id = v_id and j.is_pending_lead and j.cancelled_at is null
        and j.created_at < app.last_auto_cancel_moment_ws(j.tenant_id, j.workspace_id, p_now)
      for no key update skip locked;
      continue when not found;
      v_stage := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'cancelled');
      update public.jobs
      set is_pending_lead = false, stage_id = v_stage, stage_changed_at = p_now,
          cancelled_at = p_now, cancelled_by = null, cancel_reason = 'pending_not_confirmed', cancel_reason_text = null
      where tenant_id = v_job.tenant_id and id = v_job.id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
      values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_cancelled', null, v_stage, 'pending_not_confirmed', null, p_now);
      v_count := v_count + 1;
    exception when lock_not_available or deadlock_detected then
      -- Someone else holds a row this job's cancel needs: leave it for the next minute.
      null;
    end;
  end loop;
  return v_count;
end;
$$;


-- ---------------------------------------------------------------------------
-- 6. Rights
-- ---------------------------------------------------------------------------

revoke execute on function app.workspace_assigned_only(uuid, uuid), app.workspace_field_payment_allowed(uuid, uuid),
  app.workspace_payment_stage_json(uuid, uuid), app.last_auto_cancel_moment_ws(uuid, uuid, timestamptz),
  app.payment_stage_blocks(public.jobs, integer), app.tg_jobs_payment_stage_required(),
  app.tg_workspaces_rules_guard(), app.tg_workspace_stages_payment_stage(), app.tg_workspace_stages_payment_order()
from public, anon, authenticated;
-- Called inside the pipeline check, which runs as the person; it only reads their own company's rows.
revoke execute on function app.payment_order_loosened(jsonb) from public, anon;
grant execute on function app.payment_order_loosened(jsonb) to authenticated, service_role;
grant execute on function app.workspace_assigned_only(uuid, uuid), app.workspace_field_payment_allowed(uuid, uuid),
  app.workspace_payment_stage_json(uuid, uuid), app.last_auto_cancel_moment_ws(uuid, uuid, timestamptz),
  app.payment_stage_blocks(public.jobs, integer)
to service_role;
