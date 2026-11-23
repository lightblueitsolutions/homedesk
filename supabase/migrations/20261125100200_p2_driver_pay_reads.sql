-- P2 step 6, driver pay 3/3: what the screens read. Tier C (money, permissions).
-- Phase 2 document section 8; decisions DL-760 to DL-775.
--
-- Reads are security definer functions that check, once, who may see what, then work the numbers
-- out with the same functions the rules use. They change nothing, so signed-in users may call them.
--   driver_pay_profiles : Payment profiles and Assign drivers (section 8.1)
--   driver_pay_preview  : the profile editor's live preview (same calculation as the real line)
--   driver_pay_payouts  : Driver payouts (section 8.1), the same rows the read rule of step 1 allows
--   driver_pay_mine     : a staff driver's own pay, on the phone
--   driver_pay_job      : tips and driver pay on the job page (the desk sees the pay at dispatch)

-- One payout line as the screens show it.
create or replace function app.driver_pay_line_json(p_line public.driver_payouts) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_line.id, 'line_kind', p_line.line_kind, 'status', p_line.status,
    'branch_id', p_line.branch_id, 'branch_name', (select b.name from public.branches b
                                                    where b.tenant_id = p_line.tenant_id and b.id = p_line.branch_id),
    'staff_id', p_line.staff_id, 'external_driver_id', p_line.external_driver_id,
    'driver_name', coalesce((select s.full_name from public.staff_profiles s where s.tenant_id = p_line.tenant_id and s.id = p_line.staff_id),
                            (select d.name from public.external_drivers d where d.tenant_id = p_line.tenant_id and d.id = p_line.external_driver_id)),
    'is_external', p_line.external_driver_id is not null,
    'profile_name', coalesce(p_line.calculation ->> 'profile_name',
                             (select p.name from public.payment_profiles p where p.tenant_id = p_line.tenant_id and p.id = p_line.profile_id)),
    'job_numbers', coalesce((select jsonb_agg(j.job_number order by j.job_number) from public.jobs j
                             where j.tenant_id = p_line.tenant_id
                               and ((p_line.trip_id is not null and j.trip_id = p_line.trip_id)
                                    or (p_line.trip_id is null and j.id = p_line.job_id))), '[]'),
    'first_job_id', (select j.id from public.jobs j
                     where j.tenant_id = p_line.tenant_id
                       and ((p_line.trip_id is not null and j.trip_id = p_line.trip_id)
                            or (p_line.trip_id is null and j.id = p_line.job_id))
                     order by j.job_number limit 1),
    'calculated_amount', p_line.calculated_amount, 'override_amount', p_line.override_amount,
    'override_reason', p_line.override_reason, 'tip_amount', p_line.tip_amount, 'payout_amount', p_line.payout_amount,
    'distance_km', p_line.calculation -> 'distance_km', 'is_distance_known', coalesce((p_line.calculation ->> 'is_distance_known')::boolean, true),
    'order_value', p_line.calculation -> 'order_value', 'delivery_fee', p_line.calculation -> 'delivery_fee',
    'parts', coalesce(p_line.calculation -> 'parts', '[]'), 'correction_kind', p_line.calculation ->> 'kind',
    'is_full_time', coalesce((p_line.calculation ->> 'is_full_time')::boolean, false),
    'corrects_payout_id', p_line.corrects_payout_id, 'reason', p_line.reason,
    -- The trip went to another driver after this line was made (DL-767): the desk checks it.
    'is_driver_changed', p_line.line_kind = 'payout' and p_line.status = 'calculated'
       and app.driver_pay_current_driver(p_line.tenant_id, coalesce(p_line.trip_id, p_line.job_id))
           is distinct from coalesce(p_line.staff_id, p_line.external_driver_id),
    'business_date', p_line.business_date, 'created_at', p_line.created_at,
    'approved_at', p_line.approved_at,
    'approved_by_name', (select s.full_name from public.staff_profiles s where s.tenant_id = p_line.tenant_id and s.id = p_line.approved_by),
    'settled_at', p_line.settled_at,
    'settled_by_name', (select s.full_name from public.staff_profiles s where s.tenant_id = p_line.tenant_id and s.id = p_line.settled_by))
$$;

-- ---------------------------------------------------------------------------
-- Payment profiles and Assign drivers
-- ---------------------------------------------------------------------------

create or replace function public.driver_pay_profiles() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_manage  boolean := app.driver_pay_can_manage();
  v_bm      boolean := coalesce(app.is_branch_manager_role(app.current_role_id()), false);
  v_vis     uuid[] := app.visible_branch_ids();
begin
  if v_tenant is null or not (v_manage or v_bm) then
    return null;
  end if;
  return jsonb_build_object(
    'can_manage', v_manage,
    'profiles', coalesce((select jsonb_agg(jsonb_build_object(
                   'id', p.id, 'name', p.name, 'is_tips_pass_through', p.is_tips_pass_through,
                   'is_full_time', p.is_full_time, 'is_active', p.is_active,
                   'rules', app.driver_pay_profile_rules(p.tenant_id, p.id),
                   'driver_count', (select count(*) from public.driver_profile_assignments a
                                    where a.tenant_id = p.tenant_id and a.profile_id = p.id and a.is_active),
                   'line_count', (select count(*) from public.driver_payouts d
                                  where d.tenant_id = p.tenant_id and d.profile_id = p.id and d.line_kind = 'payout'))
                 order by p.is_active desc, lower(p.name))
               from public.payment_profiles p where p.tenant_id = v_tenant), '[]'),
    -- Every driver the caller may put on a profile: staff whose role is a driver, and external drivers.
    'drivers', coalesce((select jsonb_agg(x order by x ->> 'name') from (
        select jsonb_build_object('kind', 'staff', 'id', sp.id, 'name', sp.full_name, 'detail', r.name,
                                  'is_active', sp.status = 'active',
                                  'profile_id', (select a.profile_id from public.driver_profile_assignments a
                                                 where a.tenant_id = sp.tenant_id and a.staff_id = sp.id and a.is_active)) x
        from public.staff_profiles sp
        join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
        where sp.tenant_id = v_tenant and r.is_driver and sp.status <> 'disabled'
          and (v_manage or exists (select 1 from public.staff_branches sb
                                   where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id and sb.is_active
                                     and sb.branch_id = any (v_vis)))
        union all
        select jsonb_build_object('kind', 'external', 'id', d.id, 'name', d.name,
                                  'detail', coalesce(d.vehicle_type, d.vehicle_number), 'is_active', d.is_active,
                                  'profile_id', (select a.profile_id from public.driver_profile_assignments a
                                                 where a.tenant_id = d.tenant_id and a.external_driver_id = d.id and a.is_active))
        from public.external_drivers d
        where d.tenant_id = v_tenant
          and (v_manage or exists (select 1 from public.external_driver_branches eb
                                   where eb.tenant_id = d.tenant_id and eb.driver_id = d.id and eb.branch_id = any (v_vis)))
      ) t), '[]'));
end;
$$;

-- The live preview (section 8.1): type a distance, order value, delivery fee and tip, see the payout.
-- The rules are checked exactly as a save checks them, then worked out by the same calculation the
-- real line uses; tips are added only when the profile passes them through.
create or replace function public.driver_pay_preview(p_rules jsonb, p_tips_pass_through boolean, p_distance text,
                                                     p_order_value text, p_delivery_fee text, p_tip text)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_calc jsonb;
  v_tip  numeric;
begin
  if app.current_tenant_id() is null or not app.driver_pay_can_manage() then
    return null;
  end if;
  v_calc := app.driver_pay_math(app.driver_pay_clean_rules(p_rules), app.driver_pay_num(to_jsonb(p_distance), 'km'),
                                app.driver_pay_num(to_jsonb(p_order_value), 'amount'),
                                app.driver_pay_num(to_jsonb(p_delivery_fee), 'amount'));
  v_tip := case when coalesce(p_tips_pass_through, false) then coalesce(app.driver_pay_num(to_jsonb(p_tip), 'amount'), 0) else 0 end;
  return v_calc || jsonb_build_object('tip_amount', v_tip, 'payout_amount', (v_calc ->> 'amount')::numeric + v_tip);
end;
$$;

-- ---------------------------------------------------------------------------
-- Driver payouts (section 8.1): the lines of the branches where the caller approves and settles,
-- plus external drivers' lines in the branches where they dispatch (the desk sees the pay worked
-- out at dispatch). Same rows as the read rule of step 1. Newest first, at most 500.
-- ---------------------------------------------------------------------------

create or replace function public.driver_pay_payouts(p_status text default null, p_branch_id uuid default null,
                                                     p_from date default null, p_to date default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_settle   uuid[] := app.branch_ids_with('earnings.settle_driver_payouts');
  v_dispatch uuid[] := app.branch_ids_with('jobs.dispatch');
begin
  if v_tenant is null or (cardinality(v_settle) = 0 and cardinality(v_dispatch) = 0) then
    return null;
  end if;
  if p_status is not null and p_status not in ('calculated', 'approved', 'settled') then
    return null;
  end if;
  return jsonb_build_object(
    'can_settle', cardinality(v_settle) > 0,
    'can_assign', app.driver_pay_can_manage() or coalesce(app.is_branch_manager_role(app.current_role_id()), false),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b
                          where b.tenant_id = v_tenant and (b.id = any (v_settle) or b.id = any (v_dispatch))), '[]'),
    'lines', coalesce((select jsonb_agg(app.driver_pay_line_json(d)
                                        || jsonb_build_object('can_settle', d.branch_id = any (v_settle)
                                                                            and d.staff_id is distinct from v_me,
                                                              'can_override', d.staff_id is distinct from v_me
                                                                              and (d.branch_id = any (v_settle)
                                                                                   or (d.external_driver_id is not null
                                                                                       and d.branch_id = any (v_dispatch))))
                                        order by d.created_at desc, d.id)
                       from (select * from public.driver_payouts d
                             where d.tenant_id = v_tenant
                               and (d.branch_id = any (v_settle)
                                    or (d.external_driver_id is not null and d.branch_id = any (v_dispatch)))
                               and (p_status is null or d.status = p_status)
                               and (p_branch_id is null or d.branch_id = p_branch_id)
                               and (p_from is null or d.business_date >= p_from)
                               and (p_to is null or d.business_date <= p_to)
                             order by d.created_at desc, d.id
                             limit 500) d), '[]'));
end;
$$;

-- A staff driver's own pay on the phone: everything not yet settled, and what was settled in the
-- last 60 days.
create or replace function public.driver_pay_mine() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
begin
  if v_tenant is null or v_me is null then
    return null;
  end if;
  return jsonb_build_object(
    'profile_name', (select p.name from public.driver_profile_assignments a
                     join public.payment_profiles p on p.tenant_id = a.tenant_id and p.id = a.profile_id
                     where a.tenant_id = v_tenant and a.staff_id = v_me and a.is_active),
    'owed_amount', coalesce((select sum(d.payout_amount) from public.driver_payouts d
                             where d.tenant_id = v_tenant and d.staff_id = v_me and d.status <> 'settled'), 0),
    'approved_amount', coalesce((select sum(d.payout_amount) from public.driver_payouts d
                                 where d.tenant_id = v_tenant and d.staff_id = v_me and d.status = 'approved'), 0),
    'lines', coalesce((select jsonb_agg(app.driver_pay_line_json(d) order by d.created_at desc, d.id)
                       from (select * from public.driver_payouts d
                             where d.tenant_id = v_tenant and d.staff_id = v_me
                               and (d.status <> 'settled' or d.settled_at > now() - interval '60 days')
                             order by d.created_at desc limit 300) d), '[]'));
end;
$$;

-- Tips and driver pay on the job page. Tips: everyone who sees the job's money sees them; adding
-- one needs "Record payments" on the job. Driver pay lines: people who approve and settle in the
-- branch, the desk (dispatch) for external drivers, and the driver on their own line.
create or replace function public.driver_pay_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_bill     uuid;
  v_me       uuid := app.current_staff_id();
  v_settle   boolean;
  v_dispatch boolean;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  v_settle := app.driver_pay_can_settle(v_job.branch_id);
  v_dispatch := coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch(v_job.branch_id), false);
  return jsonb_build_object(
    'job_id', v_job.id,
    'can_record_tip', app.money_may_record(v_job) and v_job.cancelled_at is null and not v_job.is_pending_lead,
    'tips_total', app.driver_pay_bill_tips(v_job.tenant_id, v_bill),
    'tips', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'amount', p.amount,
                                                          'signed_amount', p.signed_amount, 'mode_name', m.name,
                                                          'is_cash_like', p.is_cash_like, 'reference', p.reference,
                                                          'collected_by_name', coalesce(cs.full_name, d.name),
                                                          'reason', p.reason, 'corrects_payment_id', p.corrects_payment_id,
                                                          'created_at', p.created_at)
                                       order by p.created_at, p.id)
                      from public.payments p
                      join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                      left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                      left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                      where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                        and (p.kind = 'tip' or exists (select 1 from public.payments o
                                                       where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id
                                                         and o.kind = 'tip'))), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked
                         and m.base_key is distinct from 'pay_later' and m.base_key is distinct from 'loyalty_points'), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name, 'is_me', s.id = v_me)
                                             order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'lines', coalesce((select jsonb_agg(app.driver_pay_line_json(d)
                                        || jsonb_build_object('can_override', d.staff_id is distinct from v_me
                                                                              and (v_settle or (v_dispatch and d.external_driver_id is not null)))
                                        order by d.created_at, d.id)
                       from public.driver_payouts d
                       where d.tenant_id = v_job.tenant_id
                         and ((d.trip_id is not null and d.trip_id = v_job.trip_id)
                              or (d.trip_id is null and d.job_id = v_job.id))
                         and (v_settle or (v_dispatch and d.external_driver_id is not null) or d.staff_id = v_me)), '[]'));
end;
$$;

revoke execute on function app.driver_pay_line_json(public.driver_payouts) from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.driver_pay_profiles(), public.driver_pay_preview(jsonb, boolean, text, text, text, text),
  public.driver_pay_payouts(text, uuid, date, date), public.driver_pay_mine(), public.driver_pay_job(uuid)
from public, anon;
grant execute on function public.driver_pay_profiles(), public.driver_pay_preview(jsonb, boolean, text, text, text, text),
  public.driver_pay_payouts(text, uuid, date, date), public.driver_pay_mine(), public.driver_pay_job(uuid)
to authenticated, service_role;
