-- Cash can be received from every outside driver who took money on this branch's orders (DL-5413,
-- TC-P21M2-03).
--
-- An outside driver with no branch switched on is offered at dispatch for every branch, but the list
-- on Receive cash asked for a branch row, so the cash such a driver collected could not be received.
-- The list now follows the rule that money_holder_detail already has: drivers of the branch, and
-- drivers who hold money taken on its orders. Who may open the list does not change.

create or replace function public.money_receive_list(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
        and (exists (select 1 from public.external_driver_branches eb
                     where eb.tenant_id = v_tenant and eb.driver_id = d.id and eb.branch_id = p_branch_id)
             or exists (select 1 from public.payments p
                        where p.tenant_id = v_tenant and p.branch_id = p_branch_id
                          and p.collected_by_external_driver_id = d.id))
        and app.money_driver_cash(v_tenant, d.id) > 0), '[]'),
    'server_time', now()
  );
end;
$function$;
