-- P1 money 5/5: what the money screens read, and the reminders (Phase 1 sections 9.1, 9.4 to 9.7).
-- Tier C (money, permissions).
--
-- Reads are security definer functions that check, once, who may see what (job visibility, Level 1
-- or Level 2, branch scope), then work the numbers out with the same functions the rules use. They
-- change nothing, so signed-in users may call them directly. The reminders run on a schedule.

-- The cash payments that make up what a person (or external driver) still holds: newest first,
-- until the amount in hand is covered (handovers settle the oldest cash first).
create or replace function app.money_held_payments(p_tenant_id uuid, p_staff_id uuid, p_driver_id uuid, p_in_hand numeric)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_out     jsonb := '[]';
  v_running numeric := 0;
  v_row     record;
begin
  if coalesce(p_in_hand, 0) <= 0 then
    return v_out;
  end if;
  for v_row in
    select p.id, p.job_id, j.job_number, p.signed_amount, p.created_at, p.kind,
           case when p.created_by is distinct from p.collected_by_staff_id then rb.full_name end as recorded_by
    from public.payments p join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
    left join public.staff_profiles rb on rb.tenant_id = p.tenant_id and rb.id = p.created_by
    where p.tenant_id = p_tenant_id and p.is_cash_like and not p.is_desk_collection
      and ((p_staff_id is not null and p.collected_by_staff_id = p_staff_id)
           or (p_driver_id is not null and p.collected_by_external_driver_id = p_driver_id))
    order by p.created_at desc, p.id desc
  loop
    v_running := v_running + v_row.signed_amount;
    v_out := v_out || jsonb_build_object('payment_id', v_row.id, 'job_id', v_row.job_id, 'job_number', v_row.job_number,
                                         'amount', v_row.signed_amount, 'kind', v_row.kind, 'collected_at', v_row.created_at,
                                         'recorded_by', v_row.recorded_by);
    exit when v_running >= p_in_hand;
  end loop;
  return v_out;
end;
$$;

-- ---------------------------------------------------------------------------
-- Payment panel on the job sheet (Phase 1 section 9.1)
-- ---------------------------------------------------------------------------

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
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, v_bill);
  select coalesce(ts.is_completion_assigned_only, false) into v_only from public.tenant_settings ts
  where ts.tenant_id = v_job.tenant_id;
  v_only := coalesce(v_only, false);
  v_manager := coalesce(app.is_owner() or app.manages_branch(v_job.branch_id), false);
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
                          where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill), '[]'),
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
    'can', jsonb_build_object(
      'record', app.money_may_record(v_job),
      'correct', app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id),
      'final', app.money_may_record(v_job)
               and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id)),
      -- DL-098: the same rule for an advance.
      'advance', app.money_may_record(v_job)
                 and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id)),
      'override_driver_limit', v_manager and v_job.completed_at is null and v_job.cancelled_at is null,
      'edit_number', case when v_job.completed_at is null then app.money_may_record(v_job) and v_job.cancelled_at is null
                          else app.jobs_can_edit(v_job) end)
  );
end;
$$;

comment on function public.money_job_panel(uuid) is
  'Everything the payment panel of a job sheet shows: the bill, its rows, fee, payments, modes and who may do what.';

-- ---------------------------------------------------------------------------
-- Field staff: my cash in hand, the jobs it came from, a handover waiting for my code (Phase 1 section 9.1)
-- ---------------------------------------------------------------------------

create or replace function public.money_my_cash() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_cash    record;
  v_hours   integer;
begin
  if v_me is null then
    return null;
  end if;
  select * into v_cash from app.money_staff_cash(v_tenant, v_me);
  select ts.cash_overdue_after_hours into v_hours from public.tenant_settings ts where ts.tenant_id = v_tenant;
  return jsonb_build_object(
    'cash_in_hand', v_cash.cash_in_hand_amount,
    'overdue', v_cash.overdue_amount,
    'oldest_collected_at', v_cash.oldest_collected_at,
    'overdue_after_hours', v_hours,
    'held', app.money_held_payments(v_tenant, v_me, null, v_cash.cash_in_hand_amount),
    'waiting', (select jsonb_build_object('attempt_id', a.id, 'counted_amount', a.counted_amount,
                                          'expected_amount', a.expected_amount, 'expires_at', a.expires_at,
                                          'wrong_tries', a.wrong_tries, 'desk_name', s.full_name, 'branch_name', b.name)
                from public.cash_handover_attempts a
                join public.staff_profiles s on s.tenant_id = a.tenant_id and s.id = a.received_by_staff_id
                join public.branches b on b.tenant_id = a.tenant_id and b.id = a.branch_id
                where a.tenant_id = v_tenant and a.from_staff_id = v_me and a.status = 'waiting' and a.expires_at > now()),
    'recent', coalesce((select jsonb_agg(x order by x ->> 'at' desc) from (
                          select jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount, 'at', h.created_at,
                                                    'to_name', s.full_name) as x
                          from public.cash_handovers h
                          join public.staff_profiles s on s.tenant_id = h.tenant_id and s.id = h.received_by_staff_id
                          where h.tenant_id = v_tenant and h.from_staff_id = v_me
                          order by h.created_at desc limit 10) r), '[]'),
    'server_time', now()
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Desk: who has cash to hand over at this branch (Level 1, Phase 1 section 9.5 step 1)
-- ---------------------------------------------------------------------------

create or replace function public.money_receive_list(p_branch_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  -- Worked out once: inside the query the planner would call it once per payment row.
  v_me     uuid := app.current_staff_id();
begin
  if v_tenant is null or p_branch_id is null or not app.money_can_receive(p_branch_id) then
    return null;
  end if;
  return jsonb_build_object(
    'staff', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'cash_in_hand', c.cash_in_hand_amount,
                                          'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at)
                       order by c.overdue_amount desc, sp.full_name)
      from (select distinct p.collected_by_staff_id as staff_id from public.payments p
            where p.tenant_id = v_tenant and p.branch_id = p_branch_id and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null
            union
            select sb.staff_id from public.staff_branches sb
            where sb.tenant_id = v_tenant and sb.branch_id = p_branch_id and sb.is_active) x
      join public.staff_profiles sp on sp.tenant_id = v_tenant and sp.id = x.staff_id
      cross join lateral app.money_staff_cash(v_tenant, x.staff_id) c
      where c.cash_in_hand_amount > 0 and x.staff_id <> v_me), '[]'),
    'drivers', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', d.id, 'name', d.name, 'pending', app.money_driver_cash(v_tenant, d.id))
                       order by d.name)
      from public.external_drivers d
      where d.tenant_id = v_tenant
        and exists (select 1 from public.external_driver_branches eb
                    where eb.tenant_id = v_tenant and eb.driver_id = d.id and eb.branch_id = p_branch_id)
        and app.money_driver_cash(v_tenant, d.id) > 0), '[]'),
    'server_time', now()
  );
end;
$$;

-- The expected total and the jobs it came from, for one person or driver (desk step 1).
create or replace function public.money_holder_detail(p_branch_id uuid, p_staff_id uuid, p_driver_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_cash   record;
  v_amount numeric;
begin
  if v_tenant is null or p_branch_id is null or not app.money_can_receive(p_branch_id) then
    return null;
  end if;
  -- Only people and drivers of this branch: who work there, or hold cash taken for it (the same
  -- people the receive list shows; review of PR 15, N1).
  if p_staff_id is not null then
    if not exists (select 1 from public.staff_branches sb where sb.tenant_id = v_tenant and sb.staff_id = p_staff_id
                                                           and sb.branch_id = p_branch_id and sb.is_active)
       and not exists (select 1 from public.payments p where p.tenant_id = v_tenant and p.branch_id = p_branch_id
                                                        and p.collected_by_staff_id = p_staff_id and p.is_cash_like
                                                        and not p.is_desk_collection) then
      return null;
    end if;
    select * into v_cash from app.money_staff_cash(v_tenant, p_staff_id);
    return jsonb_build_object('cash_in_hand', v_cash.cash_in_hand_amount, 'overdue', v_cash.overdue_amount,
                              'held', app.money_held_payments(v_tenant, p_staff_id, null, v_cash.cash_in_hand_amount));
  end if;
  if p_driver_id is null
     or (not exists (select 1 from public.external_driver_branches eb where eb.tenant_id = v_tenant
                                                                       and eb.driver_id = p_driver_id and eb.branch_id = p_branch_id)
         and not exists (select 1 from public.payments p where p.tenant_id = v_tenant and p.branch_id = p_branch_id
                                                          and p.collected_by_external_driver_id = p_driver_id)) then
    return null;
  end if;
  v_amount := app.money_driver_cash(v_tenant, p_driver_id);
  return jsonb_build_object('cash_in_hand', v_amount, 'overdue', 0,
                            'held', app.money_held_payments(v_tenant, null, p_driver_id, v_amount));
end;
$$;

-- One handover attempt, for the two people in it (both screens update from this).
create or replace function public.money_attempt(p_attempt_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'attempt_id', a.id, 'status', case when a.status = 'waiting' and a.expires_at <= now() then 'expired' else a.status end,
    'counted_amount', a.counted_amount, 'expected_amount', a.expected_amount, 'expires_at', a.expires_at,
    'wrong_tries', a.wrong_tries, 'from_name', f.full_name, 'to_name', r.full_name,
    'confirmed_at', h.created_at, 'handover_id', h.id, 'server_time', now())
  from public.cash_handover_attempts a
  join public.staff_profiles f on f.tenant_id = a.tenant_id and f.id = a.from_staff_id
  join public.staff_profiles r on r.tenant_id = a.tenant_id and r.id = a.received_by_staff_id
  left join public.cash_handovers h on h.tenant_id = a.tenant_id and h.id = a.handover_id
  where a.id = p_attempt_id and a.tenant_id = app.current_tenant_id()
    and app.current_staff_id() in (a.from_staff_id, a.received_by_staff_id)
$$;

-- ---------------------------------------------------------------------------
-- Desk statement (Phase 1 section 9.1): per desk user per day. Level 1 sees their own; Level 2
-- sees every desk user of the branches they can see.
-- ---------------------------------------------------------------------------

create or replace function public.money_desk_statement(p_day date, p_staff_id uuid default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_staff    uuid := coalesce(p_staff_id, app.current_staff_id());
  v_branches uuid[];
begin
  if v_tenant is null or p_day is null then
    return null;
  end if;
  if v_staff = v_me then
    if not (app.has_permission('money.receive_handover') or app.has_permission('money.view_all_cash')
            or exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.in_charge_staff_id = v_me
                                                         and b.is_in_charge_cash_receiver)) then
      return null;
    end if;
    v_branches := null;  -- own statement: every branch
  else
    if not app.has_permission('money.view_all_cash') then
      return null;
    end if;
    v_branches := app.visible_branch_ids();
  end if;
  if not exists (select 1 from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_staff) then
    return null;
  end if;
  -- Another desk's statement: only someone who works (or worked) in a branch the caller can see
  -- (review of PR 15, N2).
  if v_branches is not null
     and not exists (select 1 from public.staff_branches sb where sb.tenant_id = v_tenant and sb.staff_id = v_staff
                                                             and sb.branch_id = any (v_branches)) then
    return null;
  end if;
  return jsonb_build_object(
    'staff_id', v_staff,
    'name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_staff),
    'day', p_day,
    'received', coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount,
                                                              'signed_amount', case when h.kind = 'reverse' then -h.amount else h.amount end,
                                                              'from_name', coalesce(f.full_name, d.name),
                                                              'is_driver_unverified', h.kind = 'external_driver'
                                                                or (h.kind = 'reverse' and h.from_external_driver_id is not null),
                                                              'branch_name', b.name, 'reason', h.reason, 'at', h.created_at)
                                           order by h.created_at)
                          from public.cash_handovers h
                          join public.branches b on b.tenant_id = h.tenant_id and b.id = h.branch_id
                          left join public.staff_profiles f on f.tenant_id = h.tenant_id and f.id = h.from_staff_id
                          left join public.external_drivers d on d.tenant_id = h.tenant_id and d.id = h.from_external_driver_id
                          where h.tenant_id = v_tenant and h.received_by_staff_id = v_staff and h.business_date = p_day
                            and (v_branches is null or h.branch_id = any (v_branches))), '[]'),
    'collected', coalesce((select jsonb_agg(jsonb_build_object('mode_id', x.payment_mode_id, 'mode_name', x.name,
                                                               'is_cash_like', x.is_cash_like, 'amount', x.total, 'count', x.n)
                                            order by x.name)
                           from (select p.payment_mode_id, m.name, m.is_cash_like, sum(p.signed_amount) as total, count(*) as n
                                 from public.payments p
                                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                                 where p.tenant_id = v_tenant and p.collected_by_staff_id = v_staff and p.is_desk_collection
                                   and p.business_date = p_day and (v_branches is null or p.branch_id = any (v_branches))
                                 group by p.payment_mode_id, m.name, m.is_cash_like) x), '[]'),
    'staff_options', case when app.has_permission('money.view_all_cash') then coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name) order by s.full_name)
      from public.staff_profiles s
      where s.tenant_id = v_tenant and s.status = 'active'
        and (s.id = v_me or exists (select 1 from public.staff_branches sb
                                   where sb.tenant_id = v_tenant and sb.staff_id = s.id and sb.is_active
                                     and sb.branch_id = any (app.visible_branch_ids())))
        and exists (select 1 from public.roles r
                    where r.tenant_id = s.tenant_id and r.id = s.role_id and r.is_active
                      and ((r.is_built_in and r.base_key = 'owner')
                           or exists (select 1 from public.role_permissions rp
                                      where rp.tenant_id = r.tenant_id and rp.role_id = r.id and rp.is_granted
                                        and rp.permission_key = 'money.receive_handover')))), '[]') end
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Cash overview (Level 2, Phase 1 section 9.1): all staff cash in hand, overdue, external driver
-- pending, by branch.
-- ---------------------------------------------------------------------------

create or replace function public.money_cash_overview(p_branch_id uuid default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_branches uuid[];
begin
  if v_tenant is null or not app.has_permission('money.view_all_cash') then
    return null;
  end if;
  v_branches := app.visible_branch_ids();
  if p_branch_id is not null then
    if not p_branch_id = any (v_branches) then
      return null;
    end if;
    v_branches := array[p_branch_id];
  end if;
  return jsonb_build_object(
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b where b.tenant_id = v_tenant and b.id = any (app.visible_branch_ids())), '[]'),
    'staff', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'branch_id', x.branch_id,
                                          'branch_name', b.name, 'cash_in_hand', c.cash_in_hand_amount,
                                          'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at)
                       order by c.overdue_amount desc, c.cash_in_hand_amount desc, sp.full_name)
      from (select p.collected_by_staff_id as staff_id, (array_agg(p.branch_id order by p.created_at desc))[1] as branch_id
            from public.payments p
            where p.tenant_id = v_tenant and p.branch_id = any (v_branches) and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null
            group by p.collected_by_staff_id) x
      join public.staff_profiles sp on sp.tenant_id = v_tenant and sp.id = x.staff_id
      join public.branches b on b.tenant_id = v_tenant and b.id = x.branch_id
      cross join lateral app.money_staff_cash(v_tenant, x.staff_id) c
      where c.cash_in_hand_amount <> 0), '[]'),
    'drivers', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', d.id, 'name', d.name, 'pending', x.pending,
                                          'is_over_limit', x.pending > app.money_driver_limit(v_tenant))
                       order by x.pending desc, d.name)
      from (select p.collected_by_external_driver_id as driver_id, app.money_driver_cash(v_tenant, p.collected_by_external_driver_id) as pending
            from public.payments p
            where p.tenant_id = v_tenant and p.branch_id = any (v_branches) and p.collected_by_external_driver_id is not null
            group by p.collected_by_external_driver_id) x
      join public.external_drivers d on d.tenant_id = v_tenant and d.id = x.driver_id
      where x.pending <> 0), '[]'),
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('attempt_id', a.id, 'from_name', f.full_name, 'to_name', r.full_name,
                                                             'counted_amount', a.counted_amount, 'expires_at', a.expires_at))
                         from public.cash_handover_attempts a
                         join public.staff_profiles f on f.tenant_id = a.tenant_id and f.id = a.from_staff_id
                         join public.staff_profiles r on r.tenant_id = a.tenant_id and r.id = a.received_by_staff_id
                         where a.tenant_id = v_tenant and a.branch_id = any (v_branches) and a.status = 'waiting'
                           and a.expires_at > now()), '[]'),
    'handovers', coalesce((select jsonb_agg(x order by x ->> 'at' desc) from (
                             select jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount,
                                                       'from_name', coalesce(f.full_name, d.name), 'to_name', r.full_name,
                                                       'branch_name', b.name, 'at', h.created_at,
                                                       'reversed', coalesce((select sum(rv.amount) from public.cash_handovers rv
                                                                             where rv.tenant_id = h.tenant_id and rv.reverses_handover_id = h.id), 0),
                                                       'reason', h.reason) as x
                             from public.cash_handovers h
                             join public.branches b on b.tenant_id = h.tenant_id and b.id = h.branch_id
                             join public.staff_profiles r on r.tenant_id = h.tenant_id and r.id = h.received_by_staff_id
                             left join public.staff_profiles f on f.tenant_id = h.tenant_id and f.id = h.from_staff_id
                             left join public.external_drivers d on d.tenant_id = h.tenant_id and d.id = h.from_external_driver_id
                             where h.tenant_id = v_tenant and h.branch_id = any (v_branches)
                             order by h.created_at desc limit 50) s), '[]'),
    'server_time', now()
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Day-end close preview (Phase 1 section 9.6)
-- ---------------------------------------------------------------------------

create or replace function public.money_day_close_preview(p_branch_id uuid, p_day date default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_day    date;
  v_close  public.day_closes;
begin
  if v_tenant is null or p_branch_id is null or not app.money_can_close(p_branch_id) then
    return null;
  end if;
  v_day := coalesce(p_day, app.money_open_date(v_tenant, p_branch_id));
  select * into v_close from public.day_closes d where d.tenant_id = v_tenant and d.branch_id = p_branch_id
                                                  and d.business_date = v_day;
  return jsonb_build_object(
    'branch_id', p_branch_id, 'day', v_day, 'open_day', app.money_open_date(v_tenant, p_branch_id),
    'today', app.tenant_today(v_tenant),
    'closed', case when v_close.id is null then null else jsonb_build_object(
      'at', v_close.created_at, 'by', (select s.full_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_close.created_by),
      'expected', v_close.expected_desk_cash_amount, 'counted', v_close.counted_desk_cash_amount,
      'difference', v_close.difference_amount, 'reason', v_close.difference_reason) end,
    'checklist', case when v_close.id is null then app.money_day_checklist(v_tenant, p_branch_id, v_day) else v_close.checklist end,
    'recent_closes', coalesce((select jsonb_agg(jsonb_build_object('day', d.business_date, 'difference', d.difference_amount)
                                                order by d.business_date desc)
                               from (select * from public.day_closes d where d.tenant_id = v_tenant and d.branch_id = p_branch_id
                                     order by d.business_date desc limit 7) d), '[]')
  );
end;
$$;

-- Branches the person may receive cash at, or close the day of (for the screens' branch pickers).
create or replace function public.money_my_branches() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name,
                                               'can_receive', app.money_can_receive(b.id),
                                               'can_close', app.money_can_close(b.id),
                                               'is_level2', app.money_is_level2(b.id)) order by b.name), '[]')
  from public.branches b
  where b.tenant_id = app.current_tenant_id() and b.is_active
    and (app.money_can_receive(b.id) or app.money_can_close(b.id) or app.money_is_level2(b.id))
$$;

-- ---------------------------------------------------------------------------
-- Reminders (Phase 1 section 9.7), every 15 minutes, safe to repeat:
--   Cash overdue: the staff member, their branch managers and Level 2 users of their branches;
--     once when it becomes overdue, then once a day while it stays overdue.
--   Day not closed by 11:59 PM: the branch managers and the people who may close that branch's day,
--     the next morning (from 7 AM in the tenant's time zone), once.
-- ---------------------------------------------------------------------------

create table app.money_reminders_sent (
  tenant_id     uuid not null,
  kind          text not null check (kind in ('cash_overdue', 'day_not_closed')),
  subject_id    uuid not null,
  recipient_id  uuid not null,
  sent_on       date not null,
  sent_at       timestamptz not null default now(),
  primary key (tenant_id, kind, subject_id, recipient_id, sent_on)
);

revoke all on app.money_reminders_sent from public, anon, authenticated;

create or replace function app.run_money_reminders(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count   integer := 0;
  v_row     record;
  v_rcpt    uuid;
  v_day     date;
begin
  -- Cash overdue.
  for v_row in
    select x.tenant_id, x.staff_id, c.overdue_amount, sp.full_name,
           (p_now at time zone ts.time_zone)::date as local_day
    from (select distinct p.tenant_id, p.collected_by_staff_id as staff_id from public.payments p
          where p.is_cash_like and not p.is_desk_collection and p.collected_by_staff_id is not null) x
    join public.tenant_settings ts on ts.tenant_id = x.tenant_id
    join public.staff_profiles sp on sp.tenant_id = x.tenant_id and sp.id = x.staff_id
    cross join lateral app.money_staff_cash(x.tenant_id, x.staff_id, p_now) c
    where c.overdue_amount > 0
  loop
    for v_rcpt in
      select v_row.staff_id
      union
      select m from public.staff_branches sb
      cross join lateral app.money_branch_managers(v_row.tenant_id, sb.branch_id) m
      where sb.tenant_id = v_row.tenant_id and sb.staff_id = v_row.staff_id and sb.is_active
      union
      select w from public.staff_branches sb
      cross join lateral app.branch_staff_with(v_row.tenant_id, sb.branch_id, 'money.view_all_cash') w
      where sb.tenant_id = v_row.tenant_id and sb.staff_id = v_row.staff_id and sb.is_active
    loop
      insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on)
      values (v_row.tenant_id, 'cash_overdue', v_row.staff_id, v_rcpt, v_row.local_day)
      on conflict do nothing;
      if found then
        perform app.notify(v_row.tenant_id, v_rcpt, 'money.cash_overdue',
                           jsonb_build_object('name', v_row.full_name, 'amount', v_row.overdue_amount),
                           'staff_profiles', v_row.staff_id,
                           case when v_rcpt = v_row.staff_id then '/field/cash' else '/money/cash' end);
        v_count := v_count + 1;
      end if;
    end loop;
  end loop;

  -- Day not closed: yesterday (tenant time), for branches that had money that day.
  for v_row in
    select b.tenant_id, b.id as branch_id, b.name, (p_now at time zone ts.time_zone)::date - 1 as day
    from public.branches b
    join public.tenant_settings ts on ts.tenant_id = b.tenant_id
    where b.is_active and extract(hour from (p_now at time zone ts.time_zone)) >= 7
  loop
    v_day := v_row.day;
    continue when exists (select 1 from public.day_closes d where d.tenant_id = v_row.tenant_id
                                                            and d.branch_id = v_row.branch_id and d.business_date = v_day);
    continue when not (exists (select 1 from public.payments p where p.tenant_id = v_row.tenant_id
                                                               and p.branch_id = v_row.branch_id and p.business_date = v_day)
                       or exists (select 1 from public.cash_handovers h where h.tenant_id = v_row.tenant_id
                                                                     and h.branch_id = v_row.branch_id and h.business_date = v_day));
    for v_rcpt in
      select m from app.money_branch_managers(v_row.tenant_id, v_row.branch_id) m
      union
      select w from app.branch_staff_with(v_row.tenant_id, v_row.branch_id, 'money.close_day') w
    loop
      insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on)
      values (v_row.tenant_id, 'day_not_closed', v_row.branch_id, v_rcpt, v_day)
      on conflict do nothing;
      if found then
        perform app.notify(v_row.tenant_id, v_rcpt, 'money.day_not_closed',
                           jsonb_build_object('branch', v_row.name, 'day', v_day),
                           'branches', v_row.branch_id, '/money/close');
        v_count := v_count + 1;
      end if;
    end loop;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_money_reminders(timestamptz) is
  'Cash overdue and day-not-closed reminders (Phase 1 section 9.7). Run every 15 minutes by pg_cron; safe to repeat.';

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.money_held_payments(uuid, uuid, uuid, numeric), app.run_money_reminders(timestamptz),
  public.money_job_panel(uuid), public.money_my_cash(), public.money_receive_list(uuid),
  public.money_holder_detail(uuid, uuid, uuid), public.money_attempt(uuid), public.money_desk_statement(date, uuid),
  public.money_cash_overview(uuid), public.money_day_close_preview(uuid, date), public.money_my_branches()
from public, anon;
revoke execute on function app.money_held_payments(uuid, uuid, uuid, numeric), app.run_money_reminders(timestamptz)
from authenticated;
-- Reads only: signed-in users call these directly; each checks who may see what.
grant execute on function
  public.money_job_panel(uuid), public.money_my_cash(), public.money_receive_list(uuid),
  public.money_holder_detail(uuid, uuid, uuid), public.money_attempt(uuid), public.money_desk_statement(date, uuid),
  public.money_cash_overview(uuid), public.money_day_close_preview(uuid, date), public.money_my_branches()
to authenticated, service_role;
grant execute on all functions in schema app to service_role;

select cron.schedule('homedesk-money-reminders', '*/15 * * * *', $$select app.run_money_reminders()$$);
