-- Auto-close orders at the end of the day (Ibrahim, 10 Dec 2026; DL-2520 to DL-2524, DL-2535 to DL-2538).
-- Tier C (orders and money behaviour, a scheduled job). Cards TC-P5M1-01 and TC-P5M1-02.
--
-- What it does, in plain words:
--   * A company setting "Auto-close orders", off by default, with a time of day (default 11:59 PM,
--     in the company's own time zone). Only the Owner changes it. The time must be in the evening,
--     6:00 PM to 11:59 PM, so the close always ends the same business day (DL-2535).
--   * When it is on, every day at that time each order that is still open is moved to Completed,
--     exactly as if a person with full rights had completed it. Every rule that stops a person
--     completing an order stops the auto-close too: payment still due (or a payment stage not
--     reached), a proof photo, a required upload or field, a checklist, an unapproved verification.
--     Such orders stay open and their history notes once why they were not closed (DL-2522).
--   * Never closed: pending leads (they have their own daily auto-cancel), orders on hold, orders
--     waiting for a cancellation decision, orders put off to a call-back date, and orders for a
--     later day (DL-2521).
--   * Nothing about money is written or changed here. Points, driver pay, incentives and referral
--     rewards follow from Completed through the same database rules as a manual completion.
--     Late-delivery compensation does NOT: the day-end close time says nothing about when the
--     customer was served, so an auto-closed order never earns lateness compensation (DL-2536).
--   * A close moment that passed before the setting was switched on or its time changed is not
--     acted on (DL-2537).
--   * The order's history records "Closed automatically at day end"; the activity log records the
--     change as for any other change of an order. Nothing is deleted.
--
-- How it stays reliable: like the pending-lead auto-cancel, a scheduled run every minute works out
-- each company's latest close moment. It acts only during the hour after that moment (so a short
-- scheduler gap is caught up, but an order whose payment is collected at 10 AM is not closed at
-- 10:01 AM by surprise, DL-2523). Each order is locked and checked in its own small step with a
-- short lock wait, so it never deadlocks with a person's save (cron-lock rules, DL-1300).

-- ---------------------------------------------------------------------------
-- 1. The setting
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_auto_close_on boolean not null default false,
  add column auto_close_at time not null default '23:59'
    constraint tenant_settings_auto_close_at_evening check (auto_close_at between '18:00' and '23:59'),
  add column auto_close_set_at timestamptz;

comment on column public.tenant_settings.is_auto_close_on is
  'Auto-close orders (DL-2520): off by default. On: open orders are completed daily at auto_close_at.';
comment on column public.tenant_settings.auto_close_at is
  'Time of day, in the company time zone, at which open orders are auto-closed (default 23:59; 18:00 to 23:59, DL-2535).';
comment on column public.tenant_settings.auto_close_set_at is
  'When the auto-close setting was last saved; close moments before it are not acted on (DL-2537).';

-- ---------------------------------------------------------------------------
-- 2. History events
-- ---------------------------------------------------------------------------

alter table public.job_stage_history drop constraint job_stage_history_event_check;
alter table public.job_stage_history add constraint job_stage_history_event_check
  check (event in ('entered', 'pending_entered', 'confirmed', 'moved', 'cancel_requested', 'cancel_rejected',
                   'cancelled', 'auto_cancelled', 'verification_approved', 'verification_rejected',
                   'auto_closed', 'auto_close_skipped'));

-- ---------------------------------------------------------------------------
-- 3. The moment and the run
-- ---------------------------------------------------------------------------

-- The most recent auto-close moment at or before p_now for a company (its own time zone).
create or replace function app.last_auto_close_moment(p_tenant_id uuid, p_now timestamptz default now()) returns timestamptz
language sql stable
set search_path = ''
as $$
  select case
           when ((p_now at time zone ts.time_zone)::date + ts.auto_close_at) at time zone ts.time_zone <= p_now
             then ((p_now at time zone ts.time_zone)::date + ts.auto_close_at) at time zone ts.time_zone
           else (((p_now at time zone ts.time_zone)::date - 1) + ts.auto_close_at) at time zone ts.time_zone
         end
  from public.tenant_settings ts
  where ts.tenant_id = p_tenant_id
$$;

comment on function app.last_auto_close_moment(uuid, timestamptz) is
  'The latest daily auto-close time (tenant time zone) that has already passed at p_now (DL-2520).';

-- Why an open order cannot be auto-closed now ('' = it can). Same rules as a person's completion
-- (public.move_job_stage), less the "who" rules, which are about people (DL-2524).
create or replace function app.auto_close_blocker(p_job public.jobs) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_from     public.workspace_stages;
  v_verif    public.workspace_stages;
  v_done     public.workspace_stages;
  v_blockers text[];
begin
  v_from := app.jobs_stage(p_job.tenant_id, p_job.stage_id);
  select * into v_done from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and s.tag = 'completed';
  select * into v_verif from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and s.tag = 'verification' and not s.is_hidden;
  if v_verif.id is not null
     and (v_from.sort_order < v_verif.sort_order
          or (v_from.tag = 'verification' and p_job.verification_decision is distinct from 'approved')) then
    return 'verification_required';
  end if;
  v_blockers := app.job_completion_blockers(p_job.id);
  if cardinality(v_blockers) > 0 then
    return left(array_to_string(v_blockers, ','), 60);
  end if;
  if app.payment_stage_blocks(p_job, v_done.sort_order) then
    return 'payment_due';
  end if;
  return '';
end;
$$;

create or replace function app.run_order_auto_close(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_t       record;
  v_id      uuid;
  v_job     public.jobs;
  v_done    uuid;
  v_why     text;
  v_hint    text;
  v_count   integer := 0;
begin
  -- Companies with the switch on, live, and inside the hour after today's close moment.
  for v_t in
    select x.* from (
      select ts.tenant_id, app.last_auto_close_moment(ts.tenant_id, p_now) as moment, ts.time_zone,
             ts.auto_close_set_at
      from public.tenant_settings ts
      where ts.is_auto_close_on
        and app.tenant_status(ts.tenant_id) = 'active'
    ) x
    where p_now < x.moment + interval '1 hour'
      -- A moment that passed before the setting was saved is not acted on (DL-2537).
      and (x.auto_close_set_at is null or x.auto_close_set_at <= x.moment)
  loop
    -- Candidates are read without a lock; each one is locked and checked again in its own step.
    for v_id in
      select j.id from public.jobs j
      join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = v_t.tenant_id
        and not j.is_pending_lead and j.completed_at is null and j.cancelled_at is null
        and j.cancel_requested_at is null and not j.is_deferred
        and s.tag not in ('on_hold', 'completed', 'cancelled')
        and j.created_at < v_t.moment
        and j.requested_on <= (v_t.moment at time zone v_t.time_zone)::date
        -- Noted once per close moment when it could not be closed.
        and not exists (select 1 from public.job_stage_history h
                        where h.tenant_id = j.tenant_id and h.job_id = j.id
                          and h.event = 'auto_close_skipped' and h.created_at >= v_t.moment)
      order by j.created_at
    loop
      begin
        -- The full filter again, under the lock: the order may have changed since it was read.
        select j.* into v_job from public.jobs j
        where j.tenant_id = v_t.tenant_id and j.id = v_id
          and not j.is_pending_lead and j.completed_at is null and j.cancelled_at is null
          and j.cancel_requested_at is null and not j.is_deferred
          and j.created_at < v_t.moment
          and j.requested_on <= (v_t.moment at time zone v_t.time_zone)::date
          and not exists (select 1 from public.workspace_stages s
                          where s.tenant_id = j.tenant_id and s.id = j.stage_id
                            and s.tag in ('on_hold', 'completed', 'cancelled'))
        for no key update of j skip locked;
        continue when not found;
        v_done := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'completed');
        v_why := app.auto_close_blocker(v_job);
        if v_why <> '' then
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
          values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_close_skipped', v_job.stage_id, null, v_why, null, p_now);
          continue;
        end if;
        begin
          -- Tells the late-compensation rule this completion is the day-end close (DL-2536).
          perform set_config('app.auto_close_run', 'on', true);
          update public.jobs
          set stage_id = v_done, stage_changed_at = p_now, completed_at = p_now, completed_by = null
          where tenant_id = v_job.tenant_id and id = v_job.id;
          perform set_config('app.auto_close_run', 'off', true);
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
          values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_closed', v_job.stage_id, v_done, 'day_end', null, p_now);
          v_count := v_count + 1;
        exception when lock_not_available or deadlock_detected then
          raise;
        when others then
          perform set_config('app.auto_close_run', 'off', true);
          -- A database rule refused the completion (a check this run does not know about): the
          -- order stays open, and its history says which rule.
          get stacked diagnostics v_hint = pg_exception_hint;
          insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
          values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_close_skipped', v_job.stage_id, null,
                  left(coalesce(nullif(v_hint, ''), 'not_allowed'), 60), null, p_now);
        end;
      exception when lock_not_available or deadlock_detected then
        -- Someone else holds a row this order's close needs: leave it for the next minute.
        null;
      end;
    end loop;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_order_auto_close(timestamptz) is
  'Daily auto-close of open orders (DL-2520). Run every minute by pg_cron; acts in the hour after each company''s close time; safe to repeat.';

-- ---------------------------------------------------------------------------
-- 4. The Owner's save door (server only, as the person's live session)
-- ---------------------------------------------------------------------------

create or replace function public.auto_close_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_on   boolean;
  v_at   time;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_tenant_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  case p_action
    when 'save' then
      if not app.is_owner() then
        perform app.jobs_fail('not_allowed', 'Only the Owner can change the job rules.', '42501');
      end if;
      begin
        v_on := (v ->> 'is_on')::boolean;
        v_at := (v ->> 'at')::time;
      exception when others then
        perform app.jobs_fail('value_invalid', 'Give on or off and a time of day.', '22023');
      end;
      if v_on is null or v_at is null then
        perform app.jobs_fail('value_invalid', 'Give on or off and a time of day.', '22023');
      end if;
      v_at := date_trunc('minute', v_at)::time;
      if v_at < '18:00' or v_at > '23:59' then
        perform app.jobs_fail('auto_close_time_invalid', 'Choose a time between 6:00 PM and 11:59 PM.', '22023');
      end if;
      update public.tenant_settings
      set is_auto_close_on = v_on, auto_close_at = v_at, auto_close_set_at = now()
      where tenant_id = app.current_tenant_id();
    else
      perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true);
end;
$$;

comment on function public.auto_close_action(uuid, inet, text, jsonb) is
  'Server-only door for the auto-close setting (DL-2520). Acts as the person''s live session; Owner only.';

-- ---------------------------------------------------------------------------
-- 5. No late compensation from the day-end close (DL-2536)
-- ---------------------------------------------------------------------------

-- Same as 20261203500000, plus: nothing while app.run_order_auto_close is completing the order.
create or replace function app.tg_jobs_late_compensation() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set   public.compensation_settings;
  v_late  numeric;
  v_comp  public.compensations;
  v_staff uuid;
begin
  if old.completed_at is not null or new.completed_at is null or new.cancelled_at is not null
     or new.dispatched_at is null or new.is_number_pending then
    return null;
  end if;
  -- Late compensation is a Loyalty benefit: none while the module is off (DL-1841).
  if not app.module_on(new.tenant_id, 'loyalty') then
    return null;
  end if;
  -- The day-end auto-close: its time says nothing about when the customer was served (DL-2536).
  if current_setting('app.auto_close_run', true) = 'on' then
    return null;
  end if;
  select * into v_set from public.compensation_settings s where s.tenant_id = new.tenant_id and s.workspace_id = new.workspace_id;
  if v_set.id is null or v_set.compensation_kind = 'none' then
    return null;
  end if;
  v_late := extract(epoch from (new.completed_at - new.dispatched_at)) / 60 - v_set.promised_minutes;
  if v_late <= 0 then
    return null;
  end if;
  if v_set.compensation_kind = 'points'
     and not coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = new.tenant_id), false) then
    return null;
  end if;
  insert into public.compensations (tenant_id, branch_id, job_id, customer_id, kind, points, voucher_id, late_minutes,
                                    created_by)
  values (new.tenant_id, new.branch_id, new.id, new.customer_id, v_set.compensation_kind,
          case when v_set.compensation_kind = 'points' then v_set.compensation_points end,
          case when v_set.compensation_kind = 'voucher' then v_set.compensation_voucher_id end,
          greatest(ceil(v_late)::integer, 1),
          case when app.current_tenant_id() = new.tenant_id then app.current_staff_id() end)
  on conflict (tenant_id, job_id) do nothing
  returning * into v_comp;
  if v_comp.id is null then
    return null;
  end if;
  if not v_set.needs_approval then
    perform app.offers_give_compensation(v_comp, null);
    return null;
  end if;
  for v_staff in select s from app.branch_staff_with(new.tenant_id, new.branch_id, 'loyalty.approve_compensation') s loop
    perform app.notify(new.tenant_id, v_staff, 'loyalty.compensation_waiting',
                       jsonb_build_object('job_number', new.job_number, 'minutes', v_comp.late_minutes),
                       'jobs', new.id, '/jobs/' || new.id);
  end loop;
  return null;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. The one-time key door knows the auto-close door (Standard 1.3, DL-2538)
-- ---------------------------------------------------------------------------

-- Same as 20261211030000, plus 'auto_close_action' in the list of company doors.
create or replace function public.keyed_action(
  p_door text, p_session_id uuid, p_ip inet, p_action text, p_args jsonb, p_request_key text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_key   uuid;
  v_scope text;
  v_prev  jsonb;
  v_out   jsonb;
begin
  -- Every company door. money_action and pay_later_action keep their own per-row keys and are
  -- called directly (unchanged, DL-2401); the platform doors have no company.
  if p_door is null or not (p_door = any (array[
      'access_action', 'admin_action', 'ai_connector_action', 'announcements_action', 'booking_action',
      'branch_hours_action', 'complaint_photos_action', 'complaints_action', 'dashboard_action',
      'delay_alerts_action', 'driver_pay_action', 'earnings_action', 'field_action', 'field_extras_action',
      'incentive_calculator_action', 'jobs_action', 'leads_action', 'locate_action', 'memberships_action',
      'messaging_action', 'offers_action', 'offline_action', 'order_uploads_action', 'points_action',
      'referrals_action', 'retention_action', 'sms_options_action', 'staff_documents_action', 'vouchers_action',
      'setup_wizard_mark', 'auto_close_action'])) then
    perform app.jobs_fail('value_invalid', 'Unknown door.', '22023');
  end if;
  if p_action is null or p_action !~ '^[a-z_]{1,60}$' then
    perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end if;

  perform app.auth_act_as_session(p_session_id);
  v_key := app.request_key_parse(p_request_key);
  v_scope := p_door || ':' || p_action;

  v_prev := app.request_key_find(v_key, v_scope);
  if v_prev is not null then
    if app.request_key_secret_answer(v_scope) then
      perform app.jobs_fail('request_key_used', 'This was already done. Refresh the page.', '22023');
    end if;
    return nullif(v_prev -> 'result', 'null'::jsonb);
  end if;

  if p_door = 'access_action' then
    -- The older door takes the person and the reason as separate values.
    v_out := public.access_action(p_session_id, p_ip, p_action,
                                  nullif(p_args ->> 'staff_id', '')::uuid, p_args ->> 'reason');
  elsif p_door = 'setup_wizard_mark' then
    -- The setup wizard: p_action is "done" or "skip", the step comes in the values.
    v_out := public.setup_wizard_mark(p_session_id, p_ip, p_args ->> 'step', p_action);
  else
    execute format('select public.%I($1, $2, $3, $4)', p_door)
      into v_out using p_session_id, p_ip, p_action, coalesce(p_args, '{}'::jsonb);
  end if;

  perform app.request_key_save(v_key, v_scope,
                               case when app.request_key_secret_answer(v_scope) then null else v_out end);
  return v_out;
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Rights and schedule
-- ---------------------------------------------------------------------------

revoke execute on function app.last_auto_close_moment(uuid, timestamptz), app.auto_close_blocker(public.jobs),
  app.run_order_auto_close(timestamptz), public.auto_close_action(uuid, inet, text, jsonb)
from public, anon, authenticated;
grant execute on function app.last_auto_close_moment(uuid, timestamptz), app.auto_close_blocker(public.jobs),
  app.run_order_auto_close(timestamptz), public.auto_close_action(uuid, inet, text, jsonb)
to service_role;
revoke execute on function app.tg_jobs_late_compensation() from public, anon, authenticated;
revoke execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) to service_role;

-- Every minute. Re-running this migration replaces the job of the same name.
select cron.schedule('homedesk-order-auto-close', '* * * * *', $$select app.run_order_auto_close()$$);
