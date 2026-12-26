-- Day-end close names the orders that are still out with staff (DL-5411, TC-P21M2-01).
--
-- The checklist looked only at the "in progress" stage, so an order that was sent out and not yet
-- started did not show. A new part, out_with_staff, lists every unfinished order of the branch at a
-- dispatched or in progress stage, with the person who has it. The old in_progress part stays, for
-- closes saved before this change and for screens that are still open. Nothing else changes: the
-- list does not stop the close, and only people who may close the day can read it.

create or replace function app.money_day_checklist(p_tenant_id uuid, p_branch_id uuid, p_day date) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tz      text;
  v_from    timestamptz;
  v_to      timestamptz;
  v_out     jsonb;
begin
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  v_from := (p_day::timestamp) at time zone v_tz;
  v_to := ((p_day + 1)::timestamp) at time zone v_tz;
  select jsonb_build_object(
    'in_progress', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and s.tag = 'in_progress'), '[]'),
    -- Every order that has left with someone and is not finished: sent out, or being done now.
    'out_with_staff', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'person_name', coalesce(
                         (select sp.full_name from public.staff_profiles sp
                          where sp.tenant_id = j.tenant_id and sp.id = j.driver_staff_id),
                         (select d.name from public.external_drivers d
                          where d.tenant_id = j.tenant_id and d.id = j.external_driver_id),
                         (select sp.full_name from public.job_assignments a
                          join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
                          where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
                            and a.assignment_role = 'assigned' order by a.id limit 1))) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and not j.is_pending_lead and s.tag in ('dispatched', 'in_progress')), '[]'),
    'number_pending', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and j.is_number_pending), '[]'),
    'field_cash', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'amount', c.cash_in_hand_amount,
                                          'overdue_amount', c.overdue_amount) order by sp.full_name)
      from (select distinct p.collected_by_staff_id as staff_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null) x
      join public.staff_profiles sp on sp.tenant_id = p_tenant_id and sp.id = x.staff_id
      cross join lateral app.money_staff_cash(p_tenant_id, x.staff_id) c
      where c.cash_in_hand_amount > 0), '[]'),
    'driver_cash', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', x.driver_id, 'name', d.name,
                                          'amount', app.money_driver_cash(p_tenant_id, x.driver_id)) order by d.name)
      from (select distinct p.collected_by_external_driver_id as driver_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.collected_by_external_driver_id is not null) x
      join public.external_drivers d on d.tenant_id = p_tenant_id and d.id = x.driver_id
      where app.money_driver_cash(p_tenant_id, x.driver_id) > 0), '[]'),
    'corrections', coalesce((
      select jsonb_agg(c order by c ->> 'at')
      from (
        select jsonb_build_object('type', 'payment', 'kind', p.kind, 'amount', p.amount, 'job_number', j.job_number,
                                  'at', p.created_at) as c
        from public.payments p join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
          and p.kind in ('correction_plus', 'correction_minus', 'refund')
        union all
        select jsonb_build_object('type', 'invoice_row', 'kind', 'correction', 'amount', r.amount, 'job_number', j.job_number,
                                  'at', r.created_at)
        from public.invoice_rows r join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
        where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.business_date = p_day and r.row_kind = 'correction'
        union all
        select jsonb_build_object('type', 'handover', 'kind', 'reverse', 'amount', h.amount, 'job_number', null, 'at', h.created_at)
        from public.cash_handovers h
        where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.business_date = p_day and h.kind = 'reverse'
      ) s), '[]'),
    'expected_desk_cash', app.money_expected_desk_cash(p_tenant_id, p_branch_id, p_day),
    'window_from', v_from, 'window_to', v_to
  ) into v_out;
  return v_out;
end;
$$;
