-- Phase 3 step 10: redo visits, the two money rules of section 10.2. Tier C (money). Cards
-- TC-P3M10-03 and TC-P3M10-04; decisions DL-949 to DL-951.
-- Migration 3/3. A redo visit is a job with source Redo. By default (both company switches Off):
--   * it earns no incentive: the incentive calculation for a redo job says "does not apply", so no
--     line is made, and a line a job had before it was a redo cannot exist (a redo is a redo from
--     its first entry). Driver pay and trip shares are NOT changed here (DL-950).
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
begin
  if app.complaints_redo_without_incentive(p_job_id) then
    return jsonb_build_object('applies', false, 'reason', 'redo_visit', 'lines', '[]'::jsonb);
  end if;
  return app.incentive_job_calc_core(p_rule, p_job_id);
end;
$$;

comment on function app.incentive_job_calc(jsonb, uuid) is
  'One rule''s incentive lines for one completed job. A redo visit earns nothing unless the company switched "Redo jobs earn incentives" on (Phase 3 section 10.2); otherwise the Phase 1 calculation.';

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

revoke execute on function app.complaints_redo_without_incentive(uuid), app.complaints_redo_without_invoice(uuid),
  app.incentive_job_calc(jsonb, uuid), app.incentive_job_calc_core(jsonb, uuid) from public, anon, authenticated;
grant execute on function app.complaints_redo_without_incentive(uuid), app.complaints_redo_without_invoice(uuid),
  app.incentive_job_calc(jsonb, uuid), app.incentive_job_calc_core(jsonb, uuid) to service_role;
