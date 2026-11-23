-- Phase 3 step 10: redo visits, the two money rules of section 10.2. Tier C (money). Cards
-- TC-P3M10-03, -04 and -06; decisions DL-949 to DL-951 and DL-990.
-- Migration 3/3. A redo visit is a job with source Redo. By default (both company switches Off):
--   * it earns no incentive: the incentive calculation for a redo job says "does not apply", so no
--     line is made, and a line a job had before it was a redo cannot exist (a redo is a redo from
--     its first entry).
--   * driver pay: the company chooses (Ibrahim, 23 Nov, DL-990). The switch is_redo_driver_pay is On
--     by default (pay as normal). When Off, no payout line is made for a redo visit's driver.
--   * it needs no invoice: "invoice missing" no longer stops it being Completed. The money still
--     has to balance: what is owed is paid before Completed, as for every job.
-- With the switches On a redo visit behaves like any job. The switches change nothing already
-- made: lines and completed jobs stay as they are; the next change to a job recalculates it.

-- Is this job a redo visit whose company does not pay incentives for redo visits?
create or replace function app.complaints_redo_without_incentive(p_job_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.jobs j
    left join public.escalation_settings es on es.tenant_id = j.tenant_id
    where j.id = p_job_id and j.redo_of_job_id is not null and not coalesce(es.is_redo_incentive, false))
$$;

-- Is this job a redo visit whose company does not need an invoice for redo visits?
create or replace function app.complaints_redo_without_invoice(p_job_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.jobs j
    left join public.escalation_settings es on es.tenant_id = j.tenant_id
    where j.id = p_job_id and j.redo_of_job_id is not null and not coalesce(es.is_redo_invoice_needed, false))
$$;

-- Incentive: the Phase 1 calculation keeps working exactly as before; a redo visit is stopped in
-- front of it. (The Phase 1 function is renamed, not copied, so nothing in it can drift.)
alter function app.incentive_job_calc(jsonb, uuid) rename to incentive_job_calc_core;

create or replace function app.incentive_job_calc(p_rule jsonb, p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_rule_id uuid := nullif(p_rule ->> 'id', '')::uuid;
begin
  -- A redo visit earns nothing new while the switch is Off. A line this rule already made on it
  -- (while the switch was On) is never taken back by the switch, as the Phase 1 rule DL-120 says:
  -- the calculation keeps applying to a job whose rule already has non-rejected lines.
  if app.complaints_redo_without_incentive(p_job_id)
     and not (v_rule_id is not null and exists (
                select 1 from public.incentive_lines l
                where l.job_id = p_job_id and l.rule_id = v_rule_id and l.status <> 'rejected')) then
    return jsonb_build_object('applies', false, 'reason', 'redo_visit', 'lines', '[]'::jsonb);
  end if;
  return app.incentive_job_calc_core(p_rule, p_job_id);
end;
$$;

comment on function app.incentive_job_calc(jsonb, uuid) is
  'One rule''s incentive lines for one completed job. A redo visit earns nothing new unless the company switched "Redo jobs earn incentives" on (Phase 3 section 10.2); otherwise the Phase 1 calculation.';

-- Tiers: a redo visit must not raise anyone's tier count or sales sum while redo visits earn nothing.
-- These two are the Phase 1 and PR 56 bodies with one added condition each (they cannot be wrapped:
-- they decide which jobs are counted).
create or replace function app.incentive_measure(p_rule jsonb, p_tenant_id uuid, p_staff_id uuid, p_at timestamptz)
returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tz     text := (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_tenant_id);
  v_start  timestamptz;
  v_ws     uuid[] := array(select jsonb_array_elements_text(p_rule -> 'workspace_ids')::uuid);
  v_br     uuid[] := array(select jsonb_array_elements_text(coalesce(p_rule -> 'branch_ids', '[]'))::uuid);
  v_all_br boolean := coalesce((p_rule ->> 'is_all_branches')::boolean, true);
  v_first  boolean := p_rule ->> 'who_earns' = 'first_entry';
  v_out    numeric;
begin
  v_start := (date_trunc('month', p_at at time zone v_tz)) at time zone v_tz;
  with jobs as (
    select j.id from public.jobs j
    where j.tenant_id = p_tenant_id and j.completed_at >= v_start and j.completed_at <= p_at
      and j.cancelled_at is null
      -- A redo visit counts towards a tier only when the company pays incentives on redo visits.
      and (j.redo_of_job_id is null or coalesce((select es.is_redo_incentive from public.escalation_settings es
                                                   where es.tenant_id = j.tenant_id), false))
      and j.workspace_id = any (v_ws) and (v_all_br or j.branch_id = any (v_br))
      and ((v_first and j.first_entry_by = p_staff_id)
           or (not v_first and exists (select 1 from public.job_assignments a
                                       where a.tenant_id = p_tenant_id and a.job_id = j.id
                                         and a.staff_id = p_staff_id and a.removed_at is null)))
  )
  select case when p_rule ->> 'tier_measure' = 'sales_this_month'
              then coalesce((select sum(r.amount) from public.invoice_rows r
                             where r.tenant_id = p_tenant_id and r.job_id in (select id from jobs)), 0)
              else (select count(*) from jobs)::numeric end
  into v_out;
  return v_out;
end;
$$;

create or replace function app.incentive_calc_history(p_rule public.incentive_rules, p_staff_id uuid, p_workspace_id uuid,
                                                      out jobs integer, out avg_sale numeric)
language sql stable security definer
set search_path = ''
as $$
  with mine as (
    select j.id from public.jobs j
    where j.tenant_id = p_rule.tenant_id and j.workspace_id = p_workspace_id
      and j.completed_at >= now() - interval '90 days' and j.cancelled_at is null
      -- Counted as the real run counts it: a redo visit only when the company pays incentives on them.
      and (j.redo_of_job_id is null or coalesce((select es.is_redo_incentive from public.escalation_settings es
                                                   where es.tenant_id = j.tenant_id), false))
      -- Only jobs in the plan's own branches, as the real run counts them (review S1).
      and (p_rule.is_all_branches or j.branch_id = any (p_rule.branch_ids))
      and ((p_rule.who_earns = 'first_entry' and j.first_entry_by = p_staff_id)
           or (p_rule.who_earns = 'job_team' and exists (
                 select 1 from public.job_assignments a
                 where a.tenant_id = j.tenant_id and a.job_id = j.id and a.staff_id = p_staff_id and a.removed_at is null)))
  )
  select (select count(*) from mine)::integer,
         case when (select count(*) from mine) = 0 then null
              else round((select coalesce(sum(r.amount), 0) from public.invoice_rows r
                          where r.tenant_id = p_rule.tenant_id and r.job_id in (select id from mine))
                         / (select count(*) from mine), 2) end
$$;

-- Invoice: the Phase 1 completion rule (migration 20261123100100) with one exemption.
create or replace function app.job_money_blockers(p_job_id uuid) returns text[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job  public.jobs;
  v_out  text[] := '{}';
  v_bal  numeric;
begin
  select * into v_job from public.jobs where id = p_job_id;
  if v_job.id is null then
    return v_out;
  end if;
  if not (app.money_job_invoice_amount(v_job.tenant_id, v_job.id) > 0
          or exists (select 1 from public.invoice_rows r
                     where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.row_kind = 'no_invoice')
          or app.complaints_redo_without_invoice(v_job.id)) then
    v_out := v_out || 'invoice_missing'::text;
  end if;
  select t.balance_due_amount into v_bal from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
  if v_bal > 0 then
    v_out := v_out || 'balance_due'::text;
  end if;
  return v_out;
end;
$$;

comment on function app.job_money_blockers(uuid) is
  'Money reasons a job cannot be Completed yet: invoice_missing (no invoice row and no "No invoice"; a redo visit is exempt unless the company needs invoices for redo visits), balance_due.';

-- Driver pay: the Phase 2 function that makes a driver's payout line at dispatch is renamed and wrapped,
-- as for the incentive, so nothing in it can drift. A redo visit of a company that does not pay drivers
-- for redo trips gets no line; every other job goes straight to the original.
alter function app.driver_pay_make_line(public.jobs) rename to driver_pay_make_line_core;

create or replace function app.driver_pay_make_line(p_job public.jobs) returns uuid
language plpgsql security definer
set search_path = ''
as $$
begin
  if p_job.redo_of_job_id is not null and exists (
       select 1 from public.escalation_settings es
       where es.tenant_id = p_job.tenant_id and not es.is_redo_driver_pay) then
    return null;
  end if;
  return app.driver_pay_make_line_core(p_job);
end;
$$;

comment on function app.driver_pay_make_line(public.jobs) is
  'Makes the driver payout line at dispatch. A redo visit of a company that switched "Pay drivers for redo trips" Off gets none (DL-990); otherwise as before.';

revoke execute on function app.driver_pay_make_line(public.jobs), app.driver_pay_make_line_core(public.jobs) from public, anon, authenticated;
grant execute on function app.driver_pay_make_line(public.jobs), app.driver_pay_make_line_core(public.jobs) to service_role;

revoke execute on function app.complaints_redo_without_incentive(uuid), app.complaints_redo_without_invoice(uuid),
  app.incentive_job_calc(jsonb, uuid), app.incentive_job_calc_core(jsonb, uuid) from public, anon, authenticated;
grant execute on function app.complaints_redo_without_incentive(uuid), app.complaints_redo_without_invoice(uuid),
  app.incentive_job_calc(jsonb, uuid), app.incentive_job_calc_core(jsonb, uuid) to service_role;
