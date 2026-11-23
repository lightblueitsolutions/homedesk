-- Phase 3 step 15: offline mode for the field screens (web only, narrow). Tier C (data integrity,
-- money, permissions). Phase 3 section 15; cards TC-P3M15-01 to TC-P3M15-05; decisions DL-1570 to
-- DL-1589.
--
-- What the phone may do without a connection (section 15): see today's jobs, start a job and move
-- the stage of its own jobs, record payments on its own jobs, add the proof note and proof photos.
-- Never offline: cash handover, new customers, points or vouchers, settings.
--
-- The phone keeps each change with its own one-time id and sends the changes, in order, when it is
-- back online. Every change goes through ONE server-only door (public.offline_sync) as the person's
-- live session, so every check of the online screens applies again when the change arrives: the
-- company, the job's team, the permission, the stage rules, the money rules. Nothing the phone
-- says about who it is, which company, or what it may do is trusted.
--
--   * The same change sent twice is recognised by its id (one receipt per change, kept for good) and
--     saves nothing the second time, even when two copies arrive at the same moment (a lock on the
--     id); a payment also carries that id as its one-time key, so a payment can never be doubled.
--   * Clash rule (section 15): the latest change wins. A stage or note change made on the phone
--     BEFORE someone else changed the job loses; one made AFTER wins. Either way the change that
--     lost is kept in offline_conflicts for the branch manager to review.
--   * Payments are never "overwritten": each one is added. A payment the money rules refuse when it
--     arrives (job cancelled meanwhile, more than the balance, ...) is kept in offline_conflicts as
--     well, so money taken in the field is never lost from view.

-- ---------------------------------------------------------------------------
-- The company switch (Owner only, off by default, DL-1571)
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_offline_mode_on boolean not null default false;

comment on column public.tenant_settings.is_offline_mode_on is
  'Offline mode for the field screens (Phase 3 section 15). Off by default; only the Owner changes it.';

-- ---------------------------------------------------------------------------
-- One receipt per change the phone sent (append-only). It is how a resend is recognised, and the
-- record of what happened to each offline change.
-- ---------------------------------------------------------------------------

create table public.offline_changes (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  job_id              uuid not null,
  -- The phone's own id for the change.
  client_change_id    uuid not null,
  change_kind         text not null check (change_kind in ('start', 'complete', 'note', 'payment')),
  -- What the phone sent (amount, mode, note, what it last saw), checked and trimmed.
  payload             jsonb not null,
  -- When the person made the change on the phone (the phone's clock; never later than arrival).
  changed_offline_at  timestamptz not null,
  synced_at           timestamptz not null default now(),
  -- applied: saved. overwritten: a later change by someone else won. refused: a rule said no.
  outcome             text not null check (outcome in ('applied', 'overwritten', 'refused')),
  -- The rule that refused it, or why nothing was needed ('already_done').
  outcome_key         text check (outcome_key ~ '^[a-z0-9_]{1,60}$'),
  conflict_id         uuid,
  created_at          timestamptz not null default now(),
  created_by          uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, client_change_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, conflict_id) references public.offline_conflicts (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (changed_offline_at <= synced_at),
  -- A refusal always says which rule; "already_done" is the only key a saved change can carry.
  check (case outcome when 'refused' then outcome_key is not null and outcome_key <> 'already_done'
                      when 'applied' then outcome_key is null or outcome_key = 'already_done'
                      else outcome_key is null end)
);

create index offline_changes_branch_idx on public.offline_changes (tenant_id, branch_id, synced_at desc);
create index offline_changes_job_idx on public.offline_changes (tenant_id, job_id);
create index offline_changes_conflict_idx on public.offline_changes (tenant_id, conflict_id);
create index offline_changes_created_by_idx on public.offline_changes (tenant_id, created_by, synced_at desc);

comment on table public.offline_changes is
  'One row per change a phone made offline and sent later (Phase 3 section 15): its outcome, kept for good.';

create trigger offline_changes_row_defaults before insert on public.offline_changes
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger offline_changes_refuse_update before update or delete on public.offline_changes
  for each row execute function app.tg_refuse_change();
create trigger offline_changes_refuse_truncate before truncate on public.offline_changes
  for each statement execute function app.tg_refuse_change();

alter table public.offline_changes enable row level security;
revoke all on public.offline_changes from public, anon, authenticated, service_role;
grant select on public.offline_changes to authenticated, service_role;

-- The person who sent it, and the desk of the branch (the same people who see the conflicts).
create policy offline_changes_select on public.offline_changes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])))
         or (select app.is_super_admin()));

-- A reviewed conflict is logged (who marked it reviewed, when). Nothing else on it ever changes.
create trigger offline_conflicts_activity after update on public.offline_conflicts
  for each row execute function app.tg_activity_log('jobs.offline_conflict');

-- ---------------------------------------------------------------------------
-- Shared pieces
-- ---------------------------------------------------------------------------

-- A refusal from a rule (a short key the screen turns into words), or null for an error that is
-- not a refusal (a lock, a timeout, a lost connection): those are raised again and the phone
-- simply tries later.
create or replace function app.offline_refusal_key(p_state text, p_hint text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_state in ('40001', '40P01', '55P03', '57014', '53100', '53200', '53300', '08000', '08003', '08006') then null
    when left(p_state, 2) not in ('22', '23', '42', 'P0') then null
    when p_hint ~ '^[a-z0-9_]{1,60}$' then p_hint
    else 'refused_' || lower(p_state)
  end
$$;

-- The stage, name and time the job has now (what a conflict row shows).
create or replace function app.offline_stage_value(p_job public.jobs) returns jsonb
language sql stable
set search_path = ''
as $$
  select jsonb_build_object('stage_name', s.name, 'stage_tag', s.tag, 'changed_at', p_job.stage_changed_at)
  from public.workspace_stages s where s.tenant_id = p_job.tenant_id and s.id = p_job.stage_id
$$;

-- Writes the conflict row: the change that lost, the one that won.
create or replace function app.offline_conflict(p_job public.jobs, p_key uuid, p_kind text, p_lost jsonb, p_won jsonb,
                                                p_at timestamptz) returns uuid
language sql
set search_path = ''
as $$
  insert into public.offline_conflicts (tenant_id, branch_id, job_id, client_change_id, change_kind, overwritten_value,
                                        winning_value, changed_offline_at, synced_at, created_by)
  values (p_job.tenant_id, p_job.branch_id, p_job.id, p_key, p_kind, p_lost, p_won, p_at, now(), app.current_staff_id())
  returning id
$$;

-- ---------------------------------------------------------------------------
-- The door: one offline change, as the person of a live session (server only).
-- ---------------------------------------------------------------------------

create or replace function app.offline_apply(p_change jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_change ->> 'client_change_id');
  v_kind     text := p_change ->> 'kind';
  v_at       timestamptz;
  v_prev     public.offline_changes;
  v_job      public.jobs;
  v_after    public.jobs;
  v_payload  jsonb;
  v_outcome  text;
  v_reason   text;
  v_conflict uuid;
  v_state    text;
  v_hint     text;
  v_base_at  timestamptz;
  v_target   text;
  v_tag      text;
  v_note     text;
  v_base     text;
  v_has_base boolean;
  v_amount   text;
  v_mode     uuid;
  v_ref      text;
  v_pkind    text;
  v_result   jsonb;
  v_job_id   uuid;
  v_not_on_job boolean := false;
begin
  select * into v_caller from app.jobs_caller();

  -- The phone's queue belongs to one person; another person's change is never sent as theirs.
  if (p_change ->> 'owner_staff_id') is distinct from v_caller.staff_id::text then
    perform app.jobs_fail('not_yours', 'This change was made by someone else on this phone.', '42501');
  end if;

  -- Two copies of one change arriving together wait for each other; the second finds the receipt.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.offline:' || v_caller.tenant_id::text || ':' || v_key::text, 0));
  select * into v_prev from public.offline_changes c where c.tenant_id = v_caller.tenant_id and c.client_change_id = v_key;
  if v_prev.id is not null then
    if v_prev.created_by is distinct from v_caller.staff_id then
      perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
    end if;
    return jsonb_build_object('outcome', v_prev.outcome, 'key', v_prev.outcome_key, 'repeated', true,
                              'conflict', v_prev.conflict_id is not null);
  end if;

  if not coalesce((select ts.is_offline_mode_on from public.tenant_settings ts where ts.tenant_id = v_caller.tenant_id), false) then
    perform app.jobs_fail('offline_off', 'Offline mode is switched off for this company.', '42501');
  end if;
  if v_kind is null or v_kind not in ('start', 'complete', 'note', 'payment') then
    perform app.jobs_fail('value_invalid', 'Unknown offline change.', '22023');
  end if;
  begin
    v_at := (p_change ->> 'changed_offline_at')::timestamptz;
  exception when others then
    v_at := null;
  end;
  if v_at is null then
    perform app.jobs_fail('value_invalid', 'The change has no time.', '22023');
  end if;
  -- A phone clock ahead of the server can never make a change "later" than one made after it
  -- arrived: it counts as made now (the phone's own time is kept in the receipt).
  v_payload := jsonb_build_object('phone_time', p_change ->> 'changed_offline_at');
  v_at := least(v_at, now());

  if v_kind = 'payment' then
    -- A payment is checked for shape first, so that even one on a job that is no longer the
    -- person's is kept as a complete record (below).
    v_pkind := p_change ->> 'payment_kind';
    v_amount := p_change ->> 'amount';
    v_ref := nullif(btrim(p_change ->> 'reference'), '');
    begin
      v_mode := nullif(p_change ->> 'payment_mode_id', '')::uuid;
    exception when others then
      v_mode := null;
    end;
    if v_pkind is null or v_pkind not in ('advance', 'final') or v_mode is null
       or v_amount is null or v_amount !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or (v_ref is not null and char_length(v_ref) > 80) then
      perform app.jobs_fail('value_invalid', 'The payment is not complete.', '22023');
    end if;
    v_payload := v_payload || jsonb_build_object('payment_kind', v_pkind, 'amount', v_amount, 'payment_mode_id', v_mode,
                                                 'reference', v_ref);
  end if;

  -- The caller's company and a job they may see (else "not found"); only jobs they are on.
  begin
    v_job_id := nullif(p_change ->> 'job_id', '')::uuid;
  exception when others then
    v_job_id := null;
  end;
  select * into v_job from public.jobs j where j.tenant_id = v_caller.tenant_id and j.id = v_job_id;
  if v_job.id is not null and app.can_see_job(v_job.branch_id, v_job.id) and v_job.id = any (app.my_job_ids()) then
    v_job := app.jobs_load(v_job.id);
  elsif v_kind = 'payment' and v_job.id is not null then
    -- Money taken on a job of this company that is no longer the person's (reassigned, or they
    -- left the team, while the phone was offline): nothing is recorded, but the receipt and the
    -- branch manager's review row keep it in view (DL-1585).
    v_not_on_job := true;
  else
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  v_after := v_job;

  if v_kind in ('start', 'complete') then
    -- --------------------------------------------------------------- stage
    v_target := case v_kind when 'start' then 'in_progress' else 'completed' end;
    v_note := nullif(btrim(p_change ->> 'proof_note'), '');
    begin
      v_base_at := nullif(p_change ->> 'base_stage_changed_at', '')::timestamptz;
    exception when others then
      v_base_at := null;
    end;
    v_payload := v_payload || jsonb_build_object('to', v_target, 'base_stage_changed_at', v_base_at, 'proof_note', v_note);
    v_tag := app.field_stage_tag(v_job);
    if v_tag = v_target or (v_target = 'in_progress' and v_job.completed_at is not null) then
      -- Already there (someone else did it, or a later change of this phone): nothing to save.
      v_outcome := 'applied';
      v_reason := 'already_done';
    elsif v_base_at is distinct from v_job.stage_changed_at and v_job.stage_changed_at > v_at then
      -- Someone changed the job after this change was made on the phone: theirs is later and wins.
      v_outcome := 'overwritten';
      v_conflict := app.offline_conflict(v_job, v_key, 'stage',
                                         jsonb_build_object('stage_tag', v_target, 'proof_note', v_note, 'changed_at', v_at),
                                         app.offline_stage_value(v_job), v_at);
    else
      begin
        if v_kind = 'start' then
          perform app.field_start(v_job.id);
        else
          perform app.field_complete(v_job.id, v_note);
        end if;
        v_outcome := 'applied';
      exception when others then
        get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
        v_reason := app.offline_refusal_key(v_state, v_hint);
        if v_reason is null then raise; end if;
        v_outcome := 'refused';
      end;
      if v_outcome = 'applied' and v_base_at is distinct from v_job.stage_changed_at then
        -- The job had moved since the phone last saw it, earlier than this change: this change is
        -- later and won; the stage it replaced is kept for review.
        select * into v_after from public.jobs j where j.tenant_id = v_job.tenant_id and j.id = v_job.id;
        v_conflict := app.offline_conflict(v_job, v_key, 'stage', app.offline_stage_value(v_job),
                                           app.offline_stage_value(v_after), v_at);
      end if;
    end if;

  elsif v_kind = 'note' then
    -- --------------------------------------------------------------- proof note
    v_note := nullif(btrim(p_change ->> 'note'), '');
    v_has_base := p_change ? 'base_note';
    v_base := nullif(btrim(p_change ->> 'base_note'), '');
    if v_note is null or char_length(v_note) > 1000 or v_note ~ '[\x01-\x08\x0b\x0c\x0e-\x1f\x7f]' then
      perform app.jobs_fail('note_too_long', 'Keep the note under 1000 characters.', '22023');
    end if;
    v_payload := v_payload || jsonb_build_object('note', v_note, 'base_note', v_base);
    if v_job.proof_note is not distinct from v_note then
      v_outcome := 'applied';
      v_reason := 'already_done';
    elsif v_has_base and v_job.proof_note is distinct from v_base and v_job.updated_at > v_at then
      -- The note was changed by someone after this phone's change: the later one stays.
      v_outcome := 'overwritten';
      v_conflict := app.offline_conflict(v_job, v_key, 'note', jsonb_build_object('note', v_note, 'changed_at', v_at),
                                         jsonb_build_object('note', v_job.proof_note, 'changed_at', v_job.updated_at), v_at);
    else
      begin
        if v_job.cancelled_at is not null then
          perform app.jobs_fail('job_ended', 'This job is cancelled.');
        end if;
        if not app.field_on_team(v_job) then
          perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
        end if;
        perform public.update_job_request(v_job.id, jsonb_build_object('proof_note', v_note));
        v_outcome := 'applied';
      exception when others then
        get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
        v_reason := app.offline_refusal_key(v_state, v_hint);
        if v_reason is null then raise; end if;
        v_outcome := 'refused';
      end;
      if v_outcome = 'applied' and v_has_base and v_job.proof_note is distinct from v_base then
        v_conflict := app.offline_conflict(v_job, v_key, 'note',
                                           jsonb_build_object('note', v_job.proof_note, 'changed_at', v_job.updated_at),
                                           jsonb_build_object('note', v_note, 'changed_at', v_at), v_at);
      end if;
    end if;

  else
    -- --------------------------------------------------------------- payment
    -- Never "latest wins": each payment is added, with the change id as its one-time key. Only
    -- advance or final, taken by the person themselves in the field (never a refund offline).
    if v_not_on_job then
      v_outcome := 'refused';
      v_reason := 'not_on_job';
    else
    begin
      -- Offline, Pay Later (it needs the customer's live limit) and points (never redeemed offline,
      -- section 15) are never taken.
      if exists (select 1 from public.payment_modes m where m.tenant_id = v_caller.tenant_id and m.id = v_mode
                                                         and m.base_key in ('pay_later', 'loyalty_points')) then
        perform app.jobs_fail('online_only_mode', 'This payment mode is recorded only when online.');
      end if;
      v_result := app.money_record_payment(jsonb_build_object(
        'request_key', v_key, 'job_id', v_job.id, 'kind', v_pkind, 'amount', v_amount, 'payment_mode_id', v_mode,
        'reference', v_ref, 'collected_by_staff_id', v_caller.staff_id));
      v_outcome := 'applied';
      if coalesce((v_result ->> 'repeated')::boolean, false) then
        v_reason := 'already_done';
      end if;
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
      v_reason := app.offline_refusal_key(v_state, v_hint);
      if v_reason is null then raise; end if;
      v_outcome := 'refused';
    end;
    end if;
    if v_outcome = 'refused' then
      -- Money the person says they took, that could not be recorded: the manager must see it.
      v_conflict := app.offline_conflict(v_job, v_key, 'payment',
                                         v_payload - 'phone_time' || jsonb_build_object('changed_at', v_at),
                                         jsonb_build_object('refused', v_reason), v_at);
    end if;
  end if;

  insert into public.offline_changes (tenant_id, branch_id, job_id, client_change_id, change_kind, payload, changed_offline_at,
                                      synced_at, outcome, outcome_key, conflict_id, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_key, v_kind, v_payload, v_at, now(), v_outcome, v_reason, v_conflict,
          v_caller.staff_id);
  return jsonb_build_object('outcome', v_outcome, 'key', v_reason, 'repeated', false, 'conflict', v_conflict is not null);
end;
$$;

-- The branch manager marks a conflict as reviewed (the Owner, or a manager of the job's branch).
create or replace function app.offline_review_conflict(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_row    public.offline_conflicts;
begin
  select * into v_caller from app.jobs_caller();
  begin
    select * into v_row from public.offline_conflicts c
    where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'conflict_id', '')::uuid
    for update;
  exception when invalid_text_representation then
    v_row := null;
  end;
  if v_row.id is null then
    perform app.jobs_fail('not_found', 'Not found.', 'P0002');
  end if;
  if not (v_row.branch_id = any (app.field_manager_branch_ids())) then
    perform app.jobs_fail('not_allowed', 'Only the Owner or the branch manager reviews these.', '42501');
  end if;
  if v_row.reviewed_at is not null then
    return jsonb_build_object('id', v_row.id, 'repeated', true);
  end if;
  update public.offline_conflicts set reviewed_at = now(), reviewed_by = v_caller.staff_id
  where tenant_id = v_row.tenant_id and id = v_row.id;
  return jsonb_build_object('id', v_row.id);
end;
$$;

-- The Owner switches offline mode on or off.
create or replace function app.offline_save_settings(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_on     boolean;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can switch offline mode.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_on') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Switch offline mode on or off.', '22023');
  end if;
  v_on := (p_args ->> 'is_on')::boolean;
  update public.tenant_settings set is_offline_mode_on = v_on where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('is_on', v_on);
end;
$$;

create or replace function public.offline_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'sync' then v_out := app.offline_apply(v);
    when 'review_conflict' then v_out := app.offline_review_conflict(v);
    when 'save_settings' then v_out := app.offline_save_settings(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown offline action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.offline_action(uuid, inet, text, jsonb) is
  'Server only: sends one offline change, reviews a conflict or saves the offline switch, as the person of a live session.';

-- ---------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------

-- What the phone keeps for offline use: today's open jobs the person is on (the same rules as the
-- field job view, which it reuses), what is due on each, and the company's payment modes. Nothing
-- when the company switch is off.
create or replace function public.field_offline_pack() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_set    public.tenant_settings;
  v_today  date;
  v_jobs   jsonb := '[]'::jsonb;
  v_id     uuid;
  v_panel  jsonb;
  v_pay    jsonb;
begin
  if v_tenant is null or v_me is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  select * into v_set from public.tenant_settings ts where ts.tenant_id = v_tenant;
  if not coalesce(v_set.is_offline_mode_on, false) then
    return jsonb_build_object('enabled', false, 'staff_id', v_me, 'tenant_id', v_tenant);
  end if;
  v_today := (now() at time zone v_set.time_zone)::date;
  for v_id in
    select j.id from public.jobs j
    left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
    where j.tenant_id = v_tenant and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
      and (j.requested_on <= v_today or s.tag in ('in_progress', 'dispatched'))
      and (j.driver_staff_id = v_me
           or exists (select 1 from public.job_assignments x
                      where x.tenant_id = j.tenant_id and x.job_id = j.id and x.staff_id = v_me and x.removed_at is null))
    order by case s.tag when 'in_progress' then 0 when 'dispatched' then 1 else 2 end, j.requested_on, j.dispatched_at nulls last,
             j.created_at
    limit 40
  loop
    begin
      v_panel := public.money_job_panel(v_id);
      v_pay := public.money_job_payment(v_id);
    exception when others then
      v_panel := null;
      v_pay := null;
    end;
    v_jobs := v_jobs || jsonb_build_array(jsonb_build_object(
      'job', public.field_job(v_id),
      'money', case when v_panel is null then null else jsonb_build_object(
        'balance_due', v_panel -> 'totals' -> 'balance_due',
        'has_invoice', not coalesce((v_pay ->> 'needs_invoice')::boolean, true),
        'can_record', coalesce((v_panel -> 'can' ->> 'record')::boolean, false),
        'can_final', coalesce((v_panel -> 'can' ->> 'final')::boolean, false),
        'can_advance', coalesce((v_panel -> 'can' ->> 'advance')::boolean, false),
        'external_driver', v_panel -> 'external_driver' is not null and v_panel -> 'external_driver' <> 'null'::jsonb)
      end));
  end loop;
  return jsonb_build_object(
    'enabled', true,
    'staff_id', v_me,
    'tenant_id', v_tenant,
    'server_time', now(),
    'time_zone', v_set.time_zone,
    'currency', v_set.currency_code,
    'country_code', v_set.phone_country_code,
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_tenant and m.is_active
                         and coalesce(m.base_key, '') not in ('pay_later', 'loyalty_points')), '[]'::jsonb),
    'jobs', v_jobs);
end;
$$;

-- The conflict log for the branch manager: rows the person may see (the table's own rule), newest
-- first, with job number and who made the change.
create or replace function public.offline_conflict_list(p_show_reviewed boolean default false) returns jsonb
language sql stable security invoker
set search_path = ''
as $$
  select coalesce(jsonb_agg(x.row order by x.synced_at desc), '[]'::jsonb)
  from (
    select c.synced_at, jsonb_build_object(
      'id', c.id, 'job_id', c.job_id, 'job_number', j.job_number, 'branch', b.trade_name, 'change_kind', c.change_kind,
      'overwritten', c.overwritten_value, 'winning', c.winning_value, 'changed_offline_at', c.changed_offline_at,
      'synced_at', c.synced_at, 'reviewed_at', c.reviewed_at, 'reviewed_by', r.full_name, 'made_by', m.full_name,
      'can_review', c.reviewed_at is null and c.branch_id = any (app.field_manager_branch_ids())) as row
    from public.offline_conflicts c
    join public.jobs j on j.tenant_id = c.tenant_id and j.id = c.job_id
    join public.branches b on b.tenant_id = c.tenant_id and b.id = c.branch_id
    left join public.staff_profiles m on m.tenant_id = c.tenant_id and m.id = c.created_by
    left join public.staff_profiles r on r.tenant_id = c.tenant_id and r.id = c.reviewed_by
    where c.tenant_id = (select app.current_tenant_id()) and (p_show_reviewed or c.reviewed_at is null)
    order by c.synced_at desc
    limit 200
  ) x
$$;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function app.offline_refusal_key(text, text), app.offline_stage_value(public.jobs),
  app.offline_conflict(public.jobs, uuid, text, jsonb, jsonb, timestamptz), app.offline_apply(jsonb),
  app.offline_review_conflict(jsonb), app.offline_save_settings(jsonb)
from public, anon, authenticated;
grant execute on function app.offline_refusal_key(text, text), app.offline_stage_value(public.jobs),
  app.offline_conflict(public.jobs, uuid, text, jsonb, jsonb, timestamptz), app.offline_apply(jsonb),
  app.offline_review_conflict(jsonb), app.offline_save_settings(jsonb)
to service_role;

revoke execute on function public.field_offline_pack(), public.offline_conflict_list(boolean) from public, anon;
grant execute on function public.field_offline_pack(), public.offline_conflict_list(boolean) to authenticated, service_role;

revoke execute on function public.offline_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.offline_action(uuid, inet, text, jsonb) to service_role;
