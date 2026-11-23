-- P1 money follow-ups (re-review of PR 15, N8): how far back a day can be closed. Tier C (money).
-- Replaces app.money_close_day; adds app.money_first_day. No table changes.

-- The first business day with any money of a branch (null when it has none yet).
create or replace function app.money_first_day(p_tenant_id uuid, p_branch_id uuid) returns date
language sql stable security definer
set search_path = ''
as $$
  select min(d) from (
    select min(p.business_date) as d from public.payments p where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id
    union all
    select min(r.business_date) from public.invoice_rows r where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id
    union all
    select min(f.business_date) from public.delivery_fees f where f.tenant_id = p_tenant_id and f.branch_id = p_branch_id
    union all
    select min(h.business_date) from public.cash_handovers h where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id
  ) x
$$;

create or replace function app.money_close_day(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_branch    uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_day       date;
  v_counted   numeric;
  v_expected  numeric;
  v_reason    text := app.money_text(p_args ->> 'difference_reason', 300);
  v_checklist jsonb;
  v_prev      jsonb;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('day_closes', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch)
     or not app.money_can_close(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot close the day at this branch.', '42501');
  end if;
  if coalesce(p_args ->> 'business_date', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    perform app.jobs_fail('date_invalid', 'Choose the day to close.');
  end if;
  v_day := (p_args ->> 'business_date')::date;
  -- Everything new of this branch waits while the day closes, so nothing slips into a closed day.
  perform app.money_lock_branch(v_branch, true);
  if exists (select 1 from public.day_closes d where d.tenant_id = v_caller.tenant_id and d.branch_id = v_branch
                                                 and d.business_date = v_day) then
    perform app.jobs_fail('day_closed', 'This day is already closed.');
  end if;
  -- Never a day still to come: after today is closed the open day is tomorrow, but tomorrow can
  -- only be closed once it has started (review of PR 15, B1). Closes are for ever.
  if v_day > app.money_open_date(v_caller.tenant_id, v_branch) or v_day > app.tenant_today(v_caller.tenant_id) then
    perform app.jobs_fail('day_not_started', 'This day has not started yet.');
  end if;
  -- Not a day long before the branch had money: up to 31 days back (missed closes), or any day on
  -- or after the branch's first money row (re-review of PR 15, N8). Keeps "recent closes" clean.
  if v_day < least(coalesce(app.money_first_day(v_caller.tenant_id, v_branch), app.tenant_today(v_caller.tenant_id)),
                   app.tenant_today(v_caller.tenant_id) - 31) then
    perform app.jobs_fail('day_too_early', 'This day is before the branch had any money.');
  end if;
  if p_args ->> 'counted_amount' = '0' or p_args ->> 'counted_amount' ~ '^0(\.0{1,2})?$' then
    v_counted := 0;
  else
    v_counted := app.money_amount(p_args ->> 'counted_amount');
  end if;
  v_checklist := app.money_day_checklist(v_caller.tenant_id, v_branch, v_day);
  v_expected := (v_checklist ->> 'expected_desk_cash')::numeric;
  if v_counted <> v_expected and v_reason is null then
    perform app.jobs_fail('difference_reason_required', 'The cash counted differs from what is expected: give the reason.');
  end if;
  insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount,
                                 difference_reason, checklist, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_day, v_expected, v_counted, case when v_counted <> v_expected then v_reason end,
          v_checklist - 'window_from' - 'window_to', v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'difference_amount', v_counted - v_expected);
end;
$$;

revoke execute on function app.money_first_day(uuid, uuid), app.money_close_day(jsonb) from public, anon, authenticated;
grant execute on function app.money_first_day(uuid, uuid), app.money_close_day(jsonb) to service_role;
