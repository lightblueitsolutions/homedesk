-- P3-M33 (fix to Phase 4 step 3, PR 75): a company whose Loyalty module is off (by plan or override)
-- while its own loyalty settings are still on could not complete any job, cancel a job paid with
-- points or carrying a voucher, cut an invoice paid with points, or use Pay Later at all: each of
-- these writes a loyalty row from inside an everyday step, and the module write guard refused it
-- (module_off). Tier C (points, money, permissions). Cards TC-P3M33-01 to TC-P3M33-05;
-- decisions DL-1840 to DL-1848.
--
--   * Loyalty adds nothing new while it is off: no points earned at Completed (DL-1840), no late
--     compensation (DL-1841), free delivery not in force (DL-1845).
--   * Loyalty records already made are still settled by everyday steps (DL-1842, DL-1843): points
--     paid on a bill go back when the job is cancelled or the bill is cut, earned points follow an
--     invoice cut or a Pay Later write-off, a cancelled job releases its voucher. Only these database
--     steps may write loyalty rows while it is off ("follow-up permission"); the Loyalty doors stay
--     refused (DL-1846).
--   * Customer wallets belong to Money (Pay Later), which is never switched off; only a wallet entry
--     outside the Pay Later part (the prepaid part, Phase 3 step 5) follows the Loyalty switch
--     (DL-1844).
--
-- Redefines (last versions): app.tg_p4_write_guard and app.p4_table_module (20261202800000),
-- app.tg_jobs_late_compensation, app.offers_free_delivery_active and app.run_free_delivery_alerts
-- (20261201200100), app.tg_p3_workspace_defaults and app.tg_p3_branch_workspace_defaults
-- (20261128000200),
-- app.tg_jobs_voucher_cancel (20261130400000). Wraps (renamed to *_core, never copied):
-- app.points_earn_for_job, app.points_give_back_over, app.points_reverse_batch (20261130000000).

-- ===========================================================================
-- 1. The follow-up permission (DL-1842)
-- ===========================================================================

-- Opens the permission for the rest of one database step and returns what it was before, so the
-- step can put it back (nested steps keep working). Transaction-local; an error undoes it with the
-- step. Callable only inside the database (definer functions), never by the server key or a person.
create or replace function app.loyalty_followup_begin() returns text
language plpgsql volatile
set search_path = ''
as $$
declare
  v_before text := coalesce(current_setting('app.loyalty_followup', true), '');
begin
  perform set_config('app.loyalty_followup', 'on', true);
  return v_before;
end;
$$;

create or replace function app.loyalty_followup_end(p_before text) returns void
language plpgsql volatile
set search_path = ''
as $$
begin
  perform set_config('app.loyalty_followup', coalesce(p_before, ''), true);
end;
$$;

comment on function app.loyalty_followup_begin() is
  'Lets an everyday database step settle loyalty records already made while Loyalty is off (DL-1842). Returns the previous value for app.loyalty_followup_end.';

-- ===========================================================================
-- 2. The write guard (same as 20261202800000, plus the follow-up permission for Loyalty)
-- ===========================================================================

create or replace function app.tg_p4_write_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_key    text;
begin
  -- Scheduled runs, sign-in steps and server steps with no person signed in are not guarded, and
  -- neither is the Super admin. Support has no write rights anywhere. The first test is the cheap
  -- one (no signed-in user at all), so bulk work by the system pays almost nothing per row.
  if auth.uid() is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_table_name = 'tenants' then
    if tg_op = 'DELETE' then v_tenant := old.id; else v_tenant := new.id; end if;
  elsif tg_op = 'DELETE' then
    v_tenant := old.tenant_id;
  else
    v_tenant := new.tenant_id;
  end if;
  if v_tenant is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  -- One full check per statement, company and module: a door that writes many rows pays once.
  v_key := concat_ws('|', auth.jwt() ->> 'session_id', v_tenant, tg_argv[0], statement_timestamp());
  if current_setting('app.p4_guard_ok', true) = v_key then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if (select app.session_user_id()) is null then
    -- A signed-in person with no live session (a door acting for an ended session) never writes
    -- into a paused company (review S3-1). Sign-in steps run before auth.uid() is set.
    if app.tenant_paused(v_tenant) then
      raise exception 'Your company''s HomeDesk subscription is overdue, so HomeDesk is read-only. Contact HomeDesk.'
        using errcode = '42501', hint = 'company_read_only';
    end if;
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if (select app.is_platform_user()) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if app.tenant_status(v_tenant) <> 'active' then
    raise exception 'Your company''s HomeDesk subscription is overdue, so HomeDesk is read-only. Contact HomeDesk.'
      using errcode = '42501', hint = 'company_read_only';
  end if;
  if tg_nargs > 0 and not app.module_on(v_tenant, tg_argv[0]) then
    -- An everyday step settling loyalty records already made (cancel, invoice cut, Pay Later
    -- write-off) may write while Loyalty is off (DL-1842). The pass is not remembered for the
    -- statement, so any other loyalty write in it is checked again.
    if tg_argv[0] = 'loyalty' and current_setting('app.loyalty_followup', true) = 'on' then
      return case when tg_op = 'DELETE' then old else new end;
    end if;
    -- The empty default settings row a new workspace or branch link gets for every module, on or
    -- off, so the module is ready when it is switched on (DL-1848). Inserts only; never remembered.
    if tg_op = 'INSERT' and current_setting('app.p4_default_rows', true) = 'on' then
      return new;
    end if;
    raise exception 'This part of HomeDesk is not in your company''s plan. Its records can be read but not changed.'
      using errcode = '42501', hint = 'module_off';
  end if;
  perform set_config('app.p4_guard_ok', v_key, true);
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

-- ===========================================================================
-- 2b. Default settings rows for a new workspace or branch link (DL-1848)
-- ===========================================================================

-- Same as 20261128000200, with the default-rows permission: adding a workspace (or linking one to a
-- branch) in a company whose Loyalty module or Appointments add-on is off made its empty default
-- settings row, which the guard refused, so the workspace could not be added (independent review
-- B1 of PR 91: a Core-plan company could not finish the setup wizard).
create or replace function app.tg_p3_workspace_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_before text := coalesce(current_setting('app.p4_default_rows', true), '');
begin
  perform set_config('app.p4_default_rows', 'on', true);
  insert into public.compensation_settings (tenant_id, workspace_id) values (new.tenant_id, new.id)
  on conflict (tenant_id, workspace_id) do nothing;
  perform set_config('app.p4_default_rows', v_before, true);
  return null;
end;
$$;

create or replace function app.tg_p3_branch_workspace_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_before text := coalesce(current_setting('app.p4_default_rows', true), '');
begin
  perform set_config('app.p4_default_rows', 'on', true);
  insert into public.appointment_settings (tenant_id, branch_id, workspace_id) values (new.tenant_id, new.branch_id, new.workspace_id)
  on conflict (tenant_id, branch_id, workspace_id) do nothing;
  perform set_config('app.p4_default_rows', v_before, true);
  return null;
end;
$$;

-- ===========================================================================
-- 3. Customer wallets belong to Money (DL-1844)
-- ===========================================================================

-- Same as 20261202800000 without wallets and wallet_entries (the wallet holds the Pay Later
-- balance, and Pay Later is part of Money, which no plan switches off), and with the Loyalty tables
-- of the open referrals and memberships steps. This is the complete list: later migrations must
-- not restate it without wallets and wallet_entries left out.
create or replace function app.p4_table_module(p_table text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_table in ('leads', 'lead_calls') then 'leads'
    when p_table in ('recurring_plans', 'recurring_plan_calls', 'recurring_plan_changes',
                     'recurring_incentive_overrides') then 'recurring_orders'
    when p_table in ('loyalty_settings', 'point_entries', 'vouchers', 'voucher_codes', 'voucher_uses',
                     'vip_settings', 'membership_packages', 'customer_memberships', 'membership_entries',
                     'referrals', 'promoters', 'promoter_pay_lines', 'wallet_share_links',
                     -- Free delivery and late compensation are loyalty benefits too (review S2-3).
                     -- promoter_pay_lines (PR 77) and wallet_share_links (PR 84) are listed ahead of
                     -- their tables; this is the one complete list (review B1 of PR 91).
                     'free_delivery_entitlements', 'compensation_settings', 'compensations', 'urgent_surcharges') then 'loyalty'
    when p_table in ('saved_reports', 'scorecard_settings') then 'insights'
    when p_table in ('appointment_settings', 'appointment_slots') then 'appointments'
  end
$$;

-- The module is fixed into each table's guard when the guard is put on: re-attach so wallets and
-- wallet_entries get the plain company-state guard.
select app.p4_attach_write_guards();

-- A prepaid sale or expiry (the prepaid part of Phase 3 step 5) still follows the Loyalty switch.
-- Spending prepaid money the customer already paid, and giving it back on a cancel or cut, are
-- Money movements and work whatever the switch (PR 84, DL-1741). Its own trigger name, so
-- re-attaching the plain guards never removes it.
drop trigger if exists a1_p4_wallet_loyalty_guard on public.wallet_entries;
create trigger a1_p4_wallet_loyalty_guard before insert on public.wallet_entries
  for each row when (new.bucket <> 'pay_later' and new.entry_kind not in ('prepaid_spend', 'prepaid_return'))
  execute function app.tg_p4_write_guard('loyalty');

-- ===========================================================================
-- 4. Nothing new while Loyalty is off (DL-1840, DL-1841, DL-1845)
-- ===========================================================================

-- Earning at Completed: the earlier function is kept as points_earn_for_job_core and is called
-- only while the company's Loyalty module is on.
alter function app.points_earn_for_job(public.jobs) rename to points_earn_for_job_core;

create or replace function app.points_earn_for_job(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  if not app.module_on(p_job.tenant_id, 'loyalty') then
    return;
  end if;
  perform app.points_earn_for_job_core(p_job);
end;
$$;

comment on function app.points_earn_for_job(public.jobs) is
  'Points earned when a job is first Completed; nothing while the company''s Loyalty module is off (DL-1840).';

-- Same as 20261201200100, plus: no compensation of any kind while the Loyalty module is off.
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

-- Same as 20261201200100, plus: free delivery is in force only while the Loyalty module is on, so a
-- company with Loyalty off can charge delivery again (its entitlements cannot be removed while the
-- module is off, DL-1845). Switching Loyalty back on brings the entitlements back as they were.
create or replace function app.offers_free_delivery_active(p_tenant_id uuid, p_customer_id uuid, p_workspace_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.module_on(p_tenant_id, 'loyalty')
     and exists (select 1 from public.free_delivery_entitlements e
                 where e.tenant_id = p_tenant_id and e.customer_id = p_customer_id and e.removed_at is null
                   and p_workspace_id = any (e.workspace_ids) and (e.ends_at is null or e.ends_at > now()))
$$;

-- Same as 20261201200100, plus: no "free delivery ending" alert while the company's Loyalty module
-- is off (free delivery is paused then, DL-1845); the alert is kept for when it is back on.
create or replace function app.run_free_delivery_alerts(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  e       record;
  v_staff uuid;
  v_n     integer := 0;
begin
  for e in
    select f.*, c.name as customer_name, c.preferred_branch_id
    from public.free_delivery_entitlements f
    join public.customers c on c.tenant_id = f.tenant_id and c.id = f.customer_id
    where f.removed_at is null and f.ending_alert_at is null and f.ends_at is not null
      and f.ends_at > p_now and f.ends_at <= p_now + interval '7 days'
      and app.module_on(f.tenant_id, 'loyalty')
    for update of f skip locked
  loop
    for v_staff in
      select distinct x from (
        select e.created_by as x where e.created_by is not null
        union all
        select s from app.branch_staff_with(e.tenant_id, e.preferred_branch_id, 'customers.manage_free_delivery') s
        where e.preferred_branch_id is not null
        union all
        select sp.id from public.staff_profiles sp join public.roles r on r.id = sp.role_id
        where e.preferred_branch_id is null and sp.tenant_id = e.tenant_id and r.base_key = 'owner' and sp.status = 'active'
      ) t
      where x is not null
    loop
      perform app.notify(e.tenant_id, v_staff, 'customers.free_delivery_ending',
                         jsonb_build_object('customer', coalesce(e.customer_name, ''),
                                            'ends_on', to_char(e.ends_at at time zone coalesce((select ts.time_zone from public.tenant_settings ts where ts.tenant_id = e.tenant_id), 'UTC'), 'DD Mon YYYY')),
                         'customers', e.customer_id, '/customers/' || e.customer_id);
    end loop;
    update public.free_delivery_entitlements set ending_alert_at = p_now where tenant_id = e.tenant_id and id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- ===========================================================================
-- 5. Everyday steps settle loyalty records already made (DL-1842, DL-1843)
-- ===========================================================================

-- Points paid above a bill go back (cancel, invoice cut, lower delivery fee, surcharge off).
alter function app.points_give_back_over(public.jobs, text, text) rename to points_give_back_over_core;

create or replace function app.points_give_back_over(p_job public.jobs, p_reason text, p_key_text text) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_before text := app.loyalty_followup_begin();
begin
  perform app.points_give_back_over_core(p_job, p_reason, p_key_text);
  perform app.loyalty_followup_end(v_before);
end;
$$;

-- Earned points taken back (invoice cut after Completed, Pay Later write-off).
alter function app.points_reverse_batch(uuid, uuid, numeric, uuid, text, uuid) rename to points_reverse_batch_core;

create or replace function app.points_reverse_batch(p_tenant_id uuid, p_batch_id uuid, p_points numeric,
                                                    p_job_id uuid, p_reason text, p_key uuid) returns numeric
language plpgsql security definer
set search_path = ''
as $$
declare
  v_before text := app.loyalty_followup_begin();
  v_out    numeric;
begin
  v_out := app.points_reverse_batch_core(p_tenant_id, p_batch_id, p_points, p_job_id, p_reason, p_key);
  perform app.loyalty_followup_end(v_before);
  return v_out;
end;
$$;

-- Taking an urgent surcharge off a job is a money correction in the customer's favour (DL-1424), so
-- it stays possible while Loyalty is off; marking a job urgent stays refused (DL-1847). The earlier
-- function is kept as offers_set_urgent_core; its rights checks (money rights, reason) are unchanged.
alter function app.offers_set_urgent(jsonb) rename to offers_set_urgent_core;

create or replace function app.offers_set_urgent(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_before text;
  v_out    jsonb;
begin
  if jsonb_typeof(p -> 'is_urgent') = 'boolean' and not (p ->> 'is_urgent')::boolean then
    v_before := app.loyalty_followup_begin();
    v_out := app.offers_set_urgent_core(p);
    perform app.loyalty_followup_end(v_before);
    return v_out;
  end if;
  return app.offers_set_urgent_core(p);
end;
$$;

-- Same as 20261130400000, with the follow-up permission: a cancelled job releases its voucher even
-- while Loyalty is off. Releasing a voucher from the Vouchers screen stays refused while it is off.
create or replace function app.tg_jobs_voucher_cancel() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_use    public.voucher_uses;
  v_before text;
begin
  v_use := app.voucher_live_use(new.tenant_id, new.id);
  if v_use.id is not null then
    v_before := app.loyalty_followup_begin();
    perform app.voucher_release_use(v_use, 'Job cancelled', md5(v_use.id::text || ':cancel')::uuid);
    perform app.loyalty_followup_end(v_before);
  end if;
  return null;
end;
$$;

-- ===========================================================================
-- 6. Rights
-- ===========================================================================

-- The permission runs only inside the database, never by the server key or a person.
revoke execute on function app.loyalty_followup_begin(), app.loyalty_followup_end(text)
from public, anon, authenticated, service_role;
-- The wrapped steps keep the rights their first versions had (database and server key only).
revoke execute on function
  app.points_earn_for_job_core(public.jobs), app.points_earn_for_job(public.jobs),
  app.points_give_back_over_core(public.jobs, text, text), app.points_give_back_over(public.jobs, text, text),
  app.points_reverse_batch_core(uuid, uuid, numeric, uuid, text, uuid),
  app.points_reverse_batch(uuid, uuid, numeric, uuid, text, uuid)
from public, anon, authenticated;
revoke execute on function app.offers_set_urgent_core(jsonb), app.offers_set_urgent(jsonb)
from public, anon, authenticated, service_role;
grant execute on function app.offers_set_urgent(jsonb) to service_role;
grant execute on function app.points_earn_for_job(public.jobs), app.points_give_back_over(public.jobs, text, text),
  app.points_reverse_batch(uuid, uuid, numeric, uuid, text, uuid)
to service_role;
-- Unchanged from their first versions.
revoke execute on function app.tg_jobs_late_compensation(), app.offers_free_delivery_active(uuid, uuid, uuid)
from public, anon;
revoke execute on function app.tg_jobs_late_compensation() from authenticated;
grant execute on function app.offers_free_delivery_active(uuid, uuid, uuid) to authenticated, service_role;
revoke execute on function app.tg_jobs_voucher_cancel() from public, anon;
grant execute on function app.tg_jobs_voucher_cancel() to authenticated, service_role;
