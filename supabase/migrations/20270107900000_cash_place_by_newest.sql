-- The cash page and the cash tile on Home (DL-5748): where a person stands is found by looking up their newest cash.
--
-- To place each person at the location where they last took cash, the function sorted every cash payment the company
-- ever had. With 26,600 of them that was half of the time, and it grew with every order. The newest one is now looked
-- up per person, on the list by date that is already there (payments_cash_staff_idx).
-- The rule stays: money given back and a correction are not taking cash, and decide only when the reader sees nothing
-- else of that person (DL-5253). Who may see it, and every amount, are unchanged. No row is touched.
CREATE OR REPLACE FUNCTION public.money_cash_overview(p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_seen     uuid[];
  v_branches uuid[];
begin
  if v_tenant is null or not app.has_permission('money.view_all_cash') then
    return null;
  end if;
  v_seen := app.visible_branch_ids_for('money');
  v_branches := v_seen;
  if p_branch_id is not null then
    if not p_branch_id = any (v_branches) then
      return null;
    end if;
    v_branches := array[p_branch_id];
  end if;
  return jsonb_build_object(
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b where b.tenant_id = v_tenant and b.id = any (v_seen)), '[]'),
    'staff', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'branch_id', x.branch_id,
                                          'branch_name', b.name, 'cash_in_hand', c.cash_in_hand_amount,
                                          'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at)
                       order by c.overdue_amount desc, c.cash_in_hand_amount desc, sp.full_name)
      from public.staff_profiles sp
      cross join lateral (
        select sp.id as staff_id, coalesce(
          (select p.branch_id from public.payments p
           where p.tenant_id = v_tenant and p.collected_by_staff_id = sp.id and p.is_cash_like and not p.is_desk_collection
             and p.branch_id = any (v_seen) and p.kind not in ('refund', 'correction_minus', 'correction_plus')
           order by p.created_at desc, p.id desc limit 1),
          (select p.branch_id from public.payments p
           where p.tenant_id = v_tenant and p.collected_by_staff_id = sp.id and p.is_cash_like and not p.is_desk_collection
             and p.branch_id = any (v_seen)
           order by p.created_at desc, p.id desc limit 1)) as branch_id) x
      join public.branches b on b.tenant_id = v_tenant and b.id = x.branch_id
      cross join lateral app.money_staff_cash(v_tenant, x.staff_id) c
      where sp.tenant_id = v_tenant and x.branch_id = any (v_branches) and c.cash_in_hand_amount <> 0), '[]'),
    'drivers', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', d.id, 'name', d.name, 'pending', x.pending,
                                          'is_over_limit', x.pending > app.money_driver_limit(v_tenant))
                       order by x.pending desc, d.name)
      from (select l.driver_id, app.money_driver_cash(v_tenant, l.driver_id) as pending
            from (select p.collected_by_external_driver_id as driver_id, (array_agg(p.branch_id order by (p.kind in ('refund', 'correction_minus', 'correction_plus')), p.created_at desc, p.id desc))[1] as branch_id
                  from public.payments p
                  where p.tenant_id = v_tenant and p.branch_id = any (v_seen) and p.is_cash_like and p.collected_by_external_driver_id is not null
                  group by p.collected_by_external_driver_id) l
            where l.branch_id = any (v_branches)) x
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
$function$;
