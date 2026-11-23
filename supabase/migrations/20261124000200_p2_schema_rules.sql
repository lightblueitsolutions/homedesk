-- P2 schema 3/5: rules the database itself keeps, whoever writes (Phase 2 Tier C items 1 to 6).
-- Card TC-P2M1-01 (schema), TC-P2M1-03 (wallet), TC-P2M1-04 (driver pay); decisions DL-200 to DL-209.
--
-- Only the rules that must hold no matter which action writes are here: default rows, the plan
-- end-date rule, no recurring job before the confirm call, the wallet balance and the Pay Later
-- limit, drivers only on payment profiles, payout lines moving forward only, and append-only
-- records. Everything else (who may do what, the hourly run, the calculations) is built by the
-- step that owns it.

-- ===========================================================================
-- Default rows: branch hours for every branch, delay alert settings for every workspace, scorecard
-- settings for every company. Made when the branch, workspace or company is made, and now for
-- those that exist already.
-- ===========================================================================

create or replace function app.tg_p2_branch_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- Section 3.1 defaults: Monday to Saturday open 09:00 to 21:00, Sunday closed.
  insert into public.branch_hours (tenant_id, branch_id, weekday, is_open, opens_at, closes_at)
  select new.tenant_id, new.id, d,
         d <= 6, case when d <= 6 then time '09:00' end, case when d <= 6 then time '21:00' end
  from generate_series(1, 7) d
  on conflict (tenant_id, branch_id, weekday) do nothing;
  return null;
end;
$$;

create trigger branches_p2_defaults after insert on public.branches
  for each row execute function app.tg_p2_branch_defaults();

create or replace function app.tg_p2_workspace_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.delay_alert_settings (tenant_id, workspace_id) values (new.tenant_id, new.id)
  on conflict (tenant_id, workspace_id) do nothing;
  return null;
end;
$$;

create trigger workspaces_p2_defaults after insert on public.workspaces
  for each row execute function app.tg_p2_workspace_defaults();

create or replace function app.tg_p2_tenant_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.scorecard_settings (tenant_id) values (new.tenant_id)
  on conflict (tenant_id) do nothing;
  return null;
end;
$$;

-- On company settings (made in the same step as the company by app.create_tenant).
create trigger tenant_settings_p2_defaults after insert on public.tenant_settings
  for each row execute function app.tg_p2_tenant_defaults();

insert into public.branch_hours (tenant_id, branch_id, weekday, is_open, opens_at, closes_at)
select b.tenant_id, b.id, d, d <= 6, case when d <= 6 then time '09:00' end, case when d <= 6 then time '21:00' end
from public.branches b cross join generate_series(1, 7) d
on conflict (tenant_id, branch_id, weekday) do nothing;

insert into public.delay_alert_settings (tenant_id, workspace_id)
select w.tenant_id, w.id from public.workspaces w
on conflict (tenant_id, workspace_id) do nothing;

insert into public.scorecard_settings (tenant_id)
select ts.tenant_id from public.tenant_settings ts
on conflict (tenant_id) do nothing;

-- Settings rows exist once per branch weekday, workspace or company: they are changed, never
-- deleted (so a missing row can never silently mean "no rule").
create or replace function app.tg_p2_refuse_delete() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Rows in % are never deleted.', tg_table_name using errcode = '42501';
end;
$$;

create trigger branch_hours_refuse_delete before delete on public.branch_hours
  for each row execute function app.tg_p2_refuse_delete();
create trigger delay_alert_settings_refuse_delete before delete on public.delay_alert_settings
  for each row execute function app.tg_p2_refuse_delete();
create trigger scorecard_settings_refuse_delete before delete on public.scorecard_settings
  for each row execute function app.tg_p2_refuse_delete();

-- Which branch, weekday, workspace or company a settings row belongs to never changes.
create or replace function app.tg_p2_settings_frozen() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Compared as whole rows so each table's own columns are read only for that table.
  if tg_table_name = 'branch_hours' then
    if (to_jsonb(new) ->> 'branch_id', to_jsonb(new) ->> 'weekday') is distinct from (to_jsonb(old) ->> 'branch_id', to_jsonb(old) ->> 'weekday') then
      raise exception 'A settings row cannot move to another branch or day.' using errcode = '42501';
    end if;
  elsif (to_jsonb(new) ->> 'workspace_id') is distinct from (to_jsonb(old) ->> 'workspace_id') then
    raise exception 'A settings row cannot move to another workspace.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger branch_hours_frozen before update on public.branch_hours
  for each row execute function app.tg_p2_settings_frozen();
create trigger delay_alert_settings_frozen before update on public.delay_alert_settings
  for each row execute function app.tg_p2_settings_frozen();

-- ===========================================================================
-- Leads and follow-up items: business records, never deleted. A finished follow-up item stays
-- finished.
-- ===========================================================================

create trigger leads_refuse_delete before delete on public.leads
  for each row execute function app.tg_p2_refuse_delete();

create or replace function app.tg_follow_up_items_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Follow-up items are never deleted.' using errcode = '42501';
  end if;
  if old.status <> 'open' then
    raise exception 'A finished follow-up item cannot change.' using errcode = '42501';
  end if;
  if (new.kind, new.customer_id, new.recurring_plan_id, new.job_id, new.dedupe_key)
     is distinct from (old.kind, old.customer_id, old.recurring_plan_id, old.job_id, old.dedupe_key) then
    raise exception 'What a follow-up item is about cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger follow_up_items_guard before update or delete on public.follow_up_items
  for each row execute function app.tg_follow_up_items_guard();

-- ===========================================================================
-- Recurring plans (Phase 2 Tier C item 2)
-- ===========================================================================

-- End date: always present (column rule) and never later than the first date plus the company's
-- maximum length (section 5.3). Checked whenever a plan is made or its dates change, against the
-- maximum in force at that moment. Ended plans never change; plans are never deleted.
create or replace function app.tg_recurring_plans_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_max smallint;
begin
  if tg_op = 'DELETE' then
    raise exception 'Recurring plans are never deleted. Cancel the plan instead.' using errcode = '42501';
  end if;

  if tg_op = 'UPDATE' then
    if old.status in ('expired', 'cancelled', 'declined') then
      raise exception 'An ended plan cannot change. Make a new plan to renew it.' using errcode = '42501';
    end if;
    if (new.customer_id, new.plan_type, new.workspace_id) is distinct from (old.customer_id, old.plan_type, old.workspace_id) then
      raise exception 'A plan''s customer, type and workspace cannot change. Make a new plan instead.' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'INSERT' or (new.first_on, new.ends_on) is distinct from (old.first_on, old.ends_on) then
    select ts.recurring_max_months into v_max from public.tenant_settings ts where ts.tenant_id = new.tenant_id;
    if new.ends_on > (new.first_on + make_interval(months => coalesce(v_max, 12)))::date then
      raise exception 'The end date can be at most % months after the first date.', coalesce(v_max, 12)
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger recurring_plans_guard before insert or update or delete on public.recurring_plans
  for each row execute function app.tg_recurring_plans_guard();

-- A job made for a plan: only for an Active (so confirmed) plan, for the plan's own customer,
-- workspace and branch, and never after the plan's end date (section 5.5 item 1; acceptance 5.7).
create or replace function app.tg_jobs_recurring_link() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_plan public.recurring_plans%rowtype;
begin
  if tg_op = 'UPDATE' then
    if (new.recurring_plan_id, new.recurring_for_on) is distinct from (old.recurring_plan_id, old.recurring_for_on) then
      raise exception 'A job''s recurring plan link cannot change.' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.recurring_plan_id is null then
    return new;
  end if;
  -- Share lock: a pause or cancel saved at the same moment waits for this job, or this job waits
  -- for it and then sees the plan no longer active.
  select * into v_plan from public.recurring_plans p
  where p.tenant_id = new.tenant_id and p.id = new.recurring_plan_id
  for share;
  if v_plan.status is distinct from 'active' or v_plan.confirmed_at is null then
    raise exception 'A job is made for a recurring plan only after its confirm call says Confirmed.' using errcode = '23514';
  end if;
  if v_plan.plan_type <> 'standing_order' then
    raise exception 'A reminder plan makes calls, not jobs.' using errcode = '23514';
  end if;
  if (new.customer_id, new.workspace_id, new.branch_id) is distinct from (v_plan.customer_id, v_plan.workspace_id, v_plan.branch_id) then
    raise exception 'A recurring job must be for the plan''s customer, workspace and branch.' using errcode = '23514';
  end if;
  if new.recurring_for_on < v_plan.first_on or new.recurring_for_on > v_plan.ends_on then
    raise exception 'A recurring job cannot be made for a date outside the plan''s dates.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger jobs_recurring_link before insert or update of recurring_plan_id, recurring_for_on on public.jobs
  for each row execute function app.tg_jobs_recurring_link();

-- ===========================================================================
-- Wallets and Pay Later (Phase 2 Tier C items 3 and 4)
-- ===========================================================================

-- The balance follows the entries: each new entry moves its wallet's balance by its signed amount,
-- in the same transaction, with the wallet row locked (two saves at once never lose one). The
-- balance can never go below zero (column rule): paying off or writing off more than is owed is
-- refused. A charge that takes the balance above the customer's limit needs a manager's reason
-- (is_over_limit with override_reason); Pay Later must be switched on for the company.
create or replace function app.tg_wallet_entries_apply() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_wallet  public.wallets%rowtype;
  v_limit   numeric(14, 2);
  v_on      boolean;
  v_after   numeric(14, 2);
  v_pay     public.payments%rowtype;
begin
  select * into v_wallet from public.wallets w
  where w.tenant_id = new.tenant_id and w.id = new.wallet_id
  for update;
  if v_wallet.customer_id is distinct from new.customer_id then
    raise exception 'A wallet entry must be for the wallet''s own customer.' using errcode = '23514';
  end if;

  -- The job, when named, is the wallet customer's own job.
  if new.job_id is not null and not exists (
       select 1 from public.jobs j
       where j.tenant_id = new.tenant_id and j.id = new.job_id and j.customer_id = new.customer_id) then
    raise exception 'A wallet entry can only name a job of the wallet''s own customer.' using errcode = '23514';
  end if;

  -- The payment, when named, is of the same company, for the wallet customer's job (the same job or
  -- bill when a job is named), read with a share lock so it cannot change under the entry. A charge
  -- is the final payment taken in the Pay Later mode; a settlement is a Pay Later settlement
  -- payment; both for exactly the entry's amount.
  if new.payment_id is not null then
    select p.* into v_pay from public.payments p
    where p.tenant_id = new.tenant_id and p.id = new.payment_id
    for share;
    if not found then
      raise exception 'A wallet entry can only point at a payment of the same company.' using errcode = '23503';
    end if;
    if not exists (select 1 from public.jobs j
                   where j.tenant_id = new.tenant_id and j.id = v_pay.job_id and j.customer_id = new.customer_id)
       or (new.job_id is not null and v_pay.job_id <> new.job_id
           and v_pay.bill_id <> (select coalesce(j.trip_id, j.id) from public.jobs j
                                 where j.tenant_id = new.tenant_id and j.id = new.job_id)) then
      raise exception 'A wallet entry can only point at a payment for the wallet customer''s same job.' using errcode = '23514';
    end if;
    if new.entry_kind = 'charge' and not (
         v_pay.kind = 'final' and v_pay.amount = new.amount
         and exists (select 1 from public.payment_modes m
                     where m.tenant_id = new.tenant_id and m.id = v_pay.payment_mode_id and m.base_key = 'pay_later')) then
      raise exception 'A Pay Later charge must be the final payment taken in the Pay Later mode, for the same amount.'
        using errcode = '23514';
    end if;
    if new.entry_kind = 'settlement' and not (v_pay.kind = 'pay_later_settlement' and v_pay.amount = new.amount) then
      raise exception 'A Pay Later settlement must be a Pay Later settlement payment for the same amount.'
        using errcode = '23514';
    end if;
  end if;

  v_after := v_wallet.pay_later_balance_amount + new.signed_amount;
  if v_after < 0 then
    raise exception 'This is more than the customer owes on Pay Later.' using errcode = '23514';
  end if;

  if new.entry_kind = 'charge' then
    select ts.is_pay_later_on, coalesce(v_wallet.pay_later_limit_amount, ts.pay_later_default_limit_amount)
      into v_on, v_limit
    from public.tenant_settings ts where ts.tenant_id = new.tenant_id;
    if not coalesce(v_on, false) then
      raise exception 'Pay Later is switched off for this company.' using errcode = '23514';
    end if;
    if v_after > v_limit and not new.is_over_limit then
      raise exception 'This takes the customer above their Pay Later limit. A manager must allow it with a reason.'
        using errcode = '23514';
    end if;
  end if;

  perform set_config('app.wallet_balance_writer', 'on', true);
  update public.wallets set pay_later_balance_amount = v_after where id = v_wallet.id;
  perform set_config('app.wallet_balance_writer', '', true);
  return null;
end;
$$;

-- After insert, so the stored signed amount is known; an error here undoes the entry too.
create trigger wallet_entries_apply after insert on public.wallet_entries
  for each row execute function app.tg_wallet_entries_apply();

-- Wallets: never deleted; the customer never changes; the balance changes only through an entry.
create or replace function app.tg_wallets_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Wallets are never deleted.' using errcode = '42501';
  end if;
  if new.customer_id is distinct from old.customer_id then
    raise exception 'A wallet belongs to one customer for good.' using errcode = '42501';
  end if;
  if new.pay_later_balance_amount is distinct from old.pay_later_balance_amount
     and current_setting('app.wallet_balance_writer', true) is distinct from 'on' then
    raise exception 'A wallet balance changes only by adding a wallet entry.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger wallets_guard before update or delete on public.wallets
  for each row execute function app.tg_wallets_guard();

-- A new wallet starts at zero: its balance is only ever the sum of its entries.
create or replace function app.tg_wallets_start_at_zero() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.pay_later_balance_amount := 0;
  return new;
end;
$$;

create trigger wallets_start_at_zero before insert on public.wallets
  for each row execute function app.tg_wallets_start_at_zero();

-- ===========================================================================
-- Payment profiles and driver payouts (Phase 2 Tier C items 5 and 6)
-- ===========================================================================

-- Only drivers can be on a profile (section 8.3): a staff member whose role is a driver, or an
-- external driver. Assignments end, they never move or restart (a new row is history).
create or replace function app.tg_driver_profile_assignments_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Driver profile history is never deleted. End the assignment instead.' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' then
    if not old.is_active
       or (new.profile_id, new.staff_id, new.external_driver_id) is distinct from (old.profile_id, old.staff_id, old.external_driver_id) then
      raise exception 'An assignment can only be ended. Assign the profile again to start a new one.' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.staff_id is not null and not exists (
       select 1 from public.staff_profiles sp
       join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
       where sp.tenant_id = new.tenant_id and sp.id = new.staff_id and r.is_driver) then
    raise exception 'Only drivers can be given a payment profile.' using errcode = '23514';
  end if;
  if not exists (select 1 from public.payment_profiles p
                 where p.tenant_id = new.tenant_id and p.id = new.profile_id and p.is_active) then
    raise exception 'This payment profile is paused.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger driver_profile_assignments_guard before insert or update or delete on public.driver_profile_assignments
  for each row execute function app.tg_driver_profile_assignments_guard();

-- Payout lines: never deleted. What, who and for what never change. The amounts (desk override,
-- tips) change only while Calculated. Status moves Calculated -> Approved -> Settled only.
create or replace function app.tg_driver_payouts_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Driver payout lines are never deleted.' using errcode = '42501';
  end if;
  -- A new line starts Calculated (it is approved and settled by the payout actions, never made so),
  -- and a staff member on it is a driver.
  if tg_op = 'INSERT' then
    if new.status <> 'calculated' or new.approved_at is not null or new.settled_at is not null then
      raise exception 'A payout line starts as Calculated.' using errcode = '23514';
    end if;
    if new.staff_id is not null and not exists (
         select 1 from public.staff_profiles sp
         join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
         where sp.tenant_id = new.tenant_id and sp.id = new.staff_id and r.is_driver) then
      raise exception 'Only drivers have payout lines.' using errcode = '23514';
    end if;
    return new;
  end if;
  if (new.branch_id, new.line_kind, new.profile_id, new.staff_id, new.external_driver_id, new.trip_id, new.job_id,
      new.calculated_amount, new.calculation, new.corrects_payout_id, new.reason, new.business_date, new.request_key)
     is distinct from
     (old.branch_id, old.line_kind, old.profile_id, old.staff_id, old.external_driver_id, old.trip_id, old.job_id,
      old.calculated_amount, old.calculation, old.corrects_payout_id, old.reason, old.business_date, old.request_key) then
    raise exception 'A payout line''s driver, job and calculation never change.' using errcode = '42501';
  end if;
  if old.status = 'settled' then
    raise exception 'A settled payout line never changes. Add a correction instead.' using errcode = '42501';
  end if;
  if (new.override_amount, new.override_reason, new.tip_amount) is distinct from (old.override_amount, old.override_reason, old.tip_amount)
     and old.status <> 'calculated' then
    raise exception 'The amount can be changed only before the line is approved.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status
     and not ((old.status = 'calculated' and new.status = 'approved') or (old.status = 'approved' and new.status = 'settled')) then
    raise exception 'A payout line cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  if (new.approved_at, new.approved_by) is distinct from (old.approved_at, old.approved_by) and old.status <> 'calculated' then
    raise exception 'An approval cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger driver_payouts_guard before insert or update or delete on public.driver_payouts
  for each row execute function app.tg_driver_payouts_guard();

-- ===========================================================================
-- Downloads: never deleted; status moves forward (queued -> preparing -> ready or failed; ready
-- -> expired); a request never changes what it asked for.
-- ===========================================================================

create or replace function app.tg_export_jobs_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Download records are never deleted.' using errcode = '42501';
  end if;
  if (new.kind, new.report_key, new.file_format, new.filters, new.request_key)
     is distinct from (old.kind, old.report_key, old.file_format, old.filters, old.request_key) then
    raise exception 'A download request cannot change what it asked for.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status
     and not ((old.status = 'queued' and new.status in ('preparing', 'failed'))
              or (old.status = 'preparing' and new.status in ('ready', 'failed'))
              or (old.status = 'ready' and new.status = 'expired')) then
    raise exception 'A download cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger export_jobs_guard before update or delete on public.export_jobs
  for each row execute function app.tg_export_jobs_guard();

-- ===========================================================================
-- Append-only records: refuse update, delete and truncate for everyone. Tables that change status
-- but are never deleted also refuse truncate.
-- ===========================================================================

create trigger lead_calls_refuse_change before update or delete on public.lead_calls
  for each row execute function app.tg_refuse_change();
create trigger recurring_plan_changes_refuse_change before update or delete on public.recurring_plan_changes
  for each row execute function app.tg_refuse_change();
create trigger recurring_plan_calls_refuse_change before update or delete on public.recurring_plan_calls
  for each row execute function app.tg_refuse_change();
create trigger next_step_answers_refuse_change before update or delete on public.next_step_answers
  for each row execute function app.tg_refuse_change();
create trigger wallet_entries_refuse_change before update or delete on public.wallet_entries
  for each row execute function app.tg_refuse_change();
create trigger reconciliation_uploads_refuse_change before update or delete on public.reconciliation_uploads
  for each row execute function app.tg_refuse_change();
create trigger reconciliation_rows_refuse_change before update or delete on public.reconciliation_rows
  for each row execute function app.tg_refuse_change();

create trigger lead_calls_refuse_truncate before truncate on public.lead_calls
  for each statement execute function app.tg_refuse_change();
create trigger recurring_plan_changes_refuse_truncate before truncate on public.recurring_plan_changes
  for each statement execute function app.tg_refuse_change();
create trigger recurring_plan_calls_refuse_truncate before truncate on public.recurring_plan_calls
  for each statement execute function app.tg_refuse_change();
create trigger next_step_answers_refuse_truncate before truncate on public.next_step_answers
  for each statement execute function app.tg_refuse_change();
create trigger wallet_entries_refuse_truncate before truncate on public.wallet_entries
  for each statement execute function app.tg_refuse_change();
create trigger reconciliation_uploads_refuse_truncate before truncate on public.reconciliation_uploads
  for each statement execute function app.tg_refuse_change();
create trigger reconciliation_rows_refuse_truncate before truncate on public.reconciliation_rows
  for each statement execute function app.tg_refuse_change();
create trigger leads_refuse_truncate before truncate on public.leads
  for each statement execute function app.tg_refuse_change();
create trigger follow_up_items_refuse_truncate before truncate on public.follow_up_items
  for each statement execute function app.tg_refuse_change();
create trigger recurring_plans_refuse_truncate before truncate on public.recurring_plans
  for each statement execute function app.tg_refuse_change();
create trigger wallets_refuse_truncate before truncate on public.wallets
  for each statement execute function app.tg_refuse_change();
create trigger driver_payouts_refuse_truncate before truncate on public.driver_payouts
  for each statement execute function app.tg_refuse_change();
create trigger driver_profile_assignments_refuse_truncate before truncate on public.driver_profile_assignments
  for each statement execute function app.tg_refuse_change();
create trigger export_jobs_refuse_truncate before truncate on public.export_jobs
  for each statement execute function app.tg_refuse_change();

-- ===========================================================================
-- Row defaults (created_at, created_by, frozen tenant) and the activity log. Free text that may
-- hold personal details is logged as [hidden].
-- ===========================================================================

create trigger branch_hours_row_defaults before insert or update on public.branch_hours
  for each row execute function app.tg_row_defaults();
create trigger branch_holidays_row_defaults before insert or update on public.branch_holidays
  for each row execute function app.tg_row_defaults();
create trigger leads_row_defaults before insert or update on public.leads
  for each row execute function app.tg_row_defaults();
create trigger follow_up_items_row_defaults before insert or update on public.follow_up_items
  for each row execute function app.tg_row_defaults();
create trigger lead_calls_row_defaults before insert on public.lead_calls
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger recurring_plans_row_defaults before insert or update on public.recurring_plans
  for each row execute function app.tg_row_defaults();
create trigger recurring_plan_changes_row_defaults before insert on public.recurring_plan_changes
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger recurring_plan_calls_row_defaults before insert on public.recurring_plan_calls
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger next_step_rules_row_defaults before insert or update on public.next_step_rules
  for each row execute function app.tg_row_defaults();
create trigger next_step_answers_row_defaults before insert on public.next_step_answers
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger wallets_row_defaults before insert or update on public.wallets
  for each row execute function app.tg_row_defaults();
create trigger wallet_entries_row_defaults before insert on public.wallet_entries
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger payment_profiles_row_defaults before insert or update on public.payment_profiles
  for each row execute function app.tg_row_defaults();
create trigger payment_profile_rules_row_defaults before insert or update on public.payment_profile_rules
  for each row execute function app.tg_row_defaults();
create trigger driver_profile_assignments_row_defaults before insert or update on public.driver_profile_assignments
  for each row execute function app.tg_row_defaults();
create trigger driver_payouts_row_defaults before insert or update on public.driver_payouts
  for each row execute function app.tg_row_defaults();
create trigger scorecard_settings_row_defaults before insert or update on public.scorecard_settings
  for each row execute function app.tg_row_defaults();
create trigger delay_alert_settings_row_defaults before insert or update on public.delay_alert_settings
  for each row execute function app.tg_row_defaults();
create trigger saved_reports_row_defaults before insert or update on public.saved_reports
  for each row execute function app.tg_row_defaults();
create trigger reconciliation_uploads_row_defaults before insert on public.reconciliation_uploads
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger reconciliation_rows_row_defaults before insert on public.reconciliation_rows
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger export_jobs_row_defaults before insert or update on public.export_jobs
  for each row execute function app.tg_row_defaults();

create trigger branch_hours_activity after insert or update on public.branch_hours
  for each row execute function app.tg_activity_log('access.branch_hours');
create trigger branch_holidays_activity after insert or update on public.branch_holidays
  for each row execute function app.tg_activity_log('access.branch_holiday');
create trigger leads_activity after insert or update on public.leads
  for each row execute function app.tg_activity_log('leads.lead', 'mobile,name,area_text,pin_code,notes,closed_reason');
create trigger follow_up_items_activity after insert or update on public.follow_up_items
  for each row execute function app.tg_activity_log('leads.follow_up_item', 'note');
create trigger lead_calls_activity after insert on public.lead_calls
  for each row execute function app.tg_activity_log('leads.call', 'reason,note');
create trigger recurring_plans_activity after insert or update on public.recurring_plans
  for each row execute function app.tg_activity_log('jobs.recurring_plan', 'needs_text,approval_note,end_reason,declined_reason_text');
create trigger recurring_plan_changes_activity after insert on public.recurring_plan_changes
  for each row execute function app.tg_activity_log('jobs.recurring_plan_change', 'reason,details');
create trigger recurring_plan_calls_activity after insert on public.recurring_plan_calls
  for each row execute function app.tg_activity_log('jobs.recurring_plan_call', 'reason_text');
create trigger next_step_rules_activity after insert or update on public.next_step_rules
  for each row execute function app.tg_activity_log('jobs.next_step_rule');
create trigger next_step_answers_activity after insert on public.next_step_answers
  for each row execute function app.tg_activity_log('jobs.next_step_answer');
create trigger wallets_activity after insert or update on public.wallets
  for each row execute function app.tg_activity_log('money.wallet');
create trigger wallet_entries_activity after insert on public.wallet_entries
  for each row execute function app.tg_activity_log('money.wallet_entry', 'reason,override_reason');
create trigger payment_profiles_activity after insert or update on public.payment_profiles
  for each row execute function app.tg_activity_log('earnings.payment_profile');
create trigger payment_profile_rules_activity after insert or update on public.payment_profile_rules
  for each row execute function app.tg_activity_log('earnings.payment_profile_rule');
create trigger driver_profile_assignments_activity after insert or update on public.driver_profile_assignments
  for each row execute function app.tg_activity_log('earnings.driver_profile_assignment');
create trigger driver_payouts_activity after insert or update on public.driver_payouts
  for each row execute function app.tg_activity_log('earnings.driver_payout', 'override_reason,reason');
create trigger scorecard_settings_activity after insert or update on public.scorecard_settings
  for each row execute function app.tg_activity_log('earnings.scorecard_settings');
create trigger delay_alert_settings_activity after insert or update on public.delay_alert_settings
  for each row execute function app.tg_activity_log('jobs.delay_alert_settings');
create trigger saved_reports_activity after insert or update on public.saved_reports
  for each row execute function app.tg_activity_log('insights.saved_report');
create trigger reconciliation_uploads_activity after insert on public.reconciliation_uploads
  for each row execute function app.tg_activity_log('insights.reconciliation_upload');
create trigger export_jobs_activity after insert or update on public.export_jobs
  for each row execute function app.tg_activity_log('insights.export', 'storage_path');
-- reconciliation_rows: one log entry per upload (above), not one per row of the file.

revoke execute on function app.tg_p2_branch_defaults(), app.tg_p2_workspace_defaults(), app.tg_p2_tenant_defaults(),
  app.tg_p2_refuse_delete(), app.tg_p2_settings_frozen(), app.tg_follow_up_items_guard(), app.tg_recurring_plans_guard(),
  app.tg_jobs_recurring_link(), app.tg_wallet_entries_apply(), app.tg_wallets_guard(), app.tg_wallets_start_at_zero(),
  app.tg_driver_profile_assignments_guard(), app.tg_driver_payouts_guard(), app.tg_export_jobs_guard()
from public, anon;
grant execute on function app.tg_p2_branch_defaults(), app.tg_p2_workspace_defaults(), app.tg_p2_tenant_defaults(),
  app.tg_p2_refuse_delete(), app.tg_p2_settings_frozen(), app.tg_follow_up_items_guard(), app.tg_recurring_plans_guard(),
  app.tg_jobs_recurring_link(), app.tg_wallet_entries_apply(), app.tg_wallets_guard(), app.tg_wallets_start_at_zero(),
  app.tg_driver_profile_assignments_guard(), app.tg_driver_payouts_guard(), app.tg_export_jobs_guard()
to authenticated, service_role;
