-- M4B, card TC-P22M4-08 (DL-5913..5915). The customer's page tells the whole story (Phase 1 section 6.1):
-- open and past orders, payments, the ratings the customer gave, and who changed what on the record.
-- One read for the page; every part keeps its own access rule. No table changes, no row changes.

create function public.customer_history(p_customer_id uuid, p_limit integer default 25) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tenant   uuid := app.current_tenant_id();
  v_limit    integer := least(greatest(coalesce(p_limit, 25), 1), 500);
  v_customer public.customers;
  v_jobs     uuid[];
  v_ratings  boolean;
  v_orders   jsonb;
  v_pay      jsonb;
  v_rate     jsonb;
  v_changes  jsonb;
begin
  if app.current_staff_id() is null then
    return null;
  end if;
  select * into v_customer from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id;
  if v_customer.id is null or not app.can_view_customer(v_customer.id) then
    return null;
  end if;
  v_ratings := app.can_view_ratings();

  -- Orders: exactly those the person finds on the board or as their own work.
  select array_agg(j.id) into v_jobs from public.jobs j
  where j.tenant_id = v_tenant and j.customer_id = v_customer.id
    and (j.branch_id = any ((select app.queue_branch_ids())::uuid[]) or j.id = any ((select app.my_job_ids_for('jobs'))::uuid[]));
  with mine as (
    select j.*, (j.completed_at is null and j.cancelled_at is null) as is_open
    from public.jobs j where j.tenant_id = v_tenant and j.id = any (v_jobs)
  )
  select jsonb_build_object(
    'open', (select count(*) from mine m where m.is_open),
    'total', (select count(*) from mine),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', j.id, 'job_number', j.job_number, 'workspace_name', w.display_name, 'branch_name', b.name,
               'stage_name', s.name, 'stage_tag', s.tag, 'is_open', j.is_open, 'is_pending_lead', j.is_pending_lead,
               'is_deferred', j.is_deferred, 'is_cancelled', j.cancelled_at is not null, 'is_completed', j.completed_at is not null,
               'needs_text', j.needs_text, 'requested_on', j.requested_on, 'created_at', j.created_at)
             order by j.is_open desc, j.created_at desc, j.id)
      from (select m.* from mine m order by m.is_open desc, m.created_at desc, m.id limit v_limit) j
      join public.workspaces w on w.tenant_id = v_tenant and w.id = j.workspace_id
      join public.branches b on b.tenant_id = v_tenant and b.id = j.branch_id
      left join public.workspace_stages s on s.tenant_id = v_tenant and s.id = j.stage_id), '[]'))
  into v_orders;

  -- Payments: the same rule as reading a payment anywhere else. A membership is paid without an order.
  with mine as (
    select p.*, m.name as mode_name, m.base_key as mode_key
    from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = v_tenant
      and (p.job_id in (select j.id from public.jobs j where j.tenant_id = v_tenant and j.customer_id = v_customer.id)
           or p.customer_membership_id in (select cm.id from public.customer_memberships cm
                                           where cm.tenant_id = v_tenant and cm.customer_id = v_customer.id))
      and (p.branch_id = any ((select app.money_branch_ids())::uuid[])
           or p.job_id = any ((select app.my_job_ids_for('money'))::uuid[])
           or p.collected_by_staff_id = (select app.current_staff_id()))
  )
  select jsonb_build_object(
    'count', (select count(*) from mine),
    -- Money that came in: a tip belongs to the person who got it, Pay Later is a promise until it is
    -- settled, and points and prepaid balance were earned or paid for before.
    'total', (select coalesce(sum(m.signed_amount), 0) from mine m
              where m.kind <> 'tip'
                and not exists (select 1 from public.payments o where o.tenant_id = v_tenant and o.id = m.corrects_payment_id and o.kind = 'tip')
                and coalesce(m.mode_key, '') not in ('pay_later', 'loyalty_points', 'prepaid_balance')),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'at', p.created_at, 'kind', p.kind, 'mode', p.mode_name, 'amount', p.signed_amount,
               'is_pay_later', p.mode_key is not distinct from 'pay_later',
               'job_id', case when p.job_id = any (v_jobs) then p.job_id end,
               'job_number', case when p.job_id = any (v_jobs) then (select j.job_number from public.jobs j where j.tenant_id = v_tenant and j.id = p.job_id) end,
               'by', coalesce((select d.full_name from public.staff_directory() d where d.id = p.collected_by_staff_id),
                              (select e.name from public.external_drivers e where e.tenant_id = v_tenant and e.id = p.collected_by_external_driver_id)))
             order by p.created_at desc, p.id)
      from (select m.* from mine m order by m.created_at desc, m.id limit v_limit) p), '[]'))
  into v_pay;

  -- Ratings: only for the people the company's rating setting names (DL-242), at their own locations.
  if v_ratings then
    with mine as (
      select r.*, j.job_number from public.ratings r
      join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
      where r.tenant_id = v_tenant and j.customer_id = v_customer.id
        and r.branch_id = any ((select app.visible_branch_ids_for('messages'))::uuid[])
    )
    select jsonb_build_object(
      'count', (select count(*) from mine),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', r.id, 'at', r.created_at, 'job_id', case when r.job_id = any (v_jobs) then r.job_id end,
                 'job_number', case when r.job_id = any (v_jobs) then r.job_number end,
                 'product_stars', r.product_stars, 'driver_stars', r.driver_stars, 'service_stars', r.service_stars,
                 'lowest_stars', r.lowest_stars, 'comment', r.comment)
               order by r.created_at desc, r.id)
        from (select m.* from mine m order by m.created_at desc, m.id limit v_limit) r), '[]'))
    into v_rate;
  end if;

  -- What was done on the record and by whom. The activity log holds no personal words, so the lines
  -- name what changed, never the old or the new value.
  with logged as (
    select l.*, case l.record_type when 'customers' then 'customer' when 'customer_addresses' then 'address' when 'customer_flags' then 'flag'
                                   when 'customer_notes' then 'note' when 'customer_people' then 'person' else 'photo' end as part
    from public.activity_log l
    where l.tenant_id = v_tenant
      and ((l.record_type = 'customers' and l.record_id = any (app.customer_family_ids(v_tenant, v_customer.id))
            and (l.record_id = v_customer.id or l.action = 'customers.customer.merged'))
        or (l.record_type = 'customer_addresses' and l.record_id in (select a.id from public.customer_addresses a where a.tenant_id = v_tenant and a.customer_id = v_customer.id))
        or (l.record_type = 'customer_flags' and l.record_id in (select f.id from public.customer_flags f where f.tenant_id = v_tenant and f.customer_id = v_customer.id))
        or (l.record_type = 'customer_notes' and l.record_id in (select n.id from public.customer_notes n where n.tenant_id = v_tenant and n.customer_id = v_customer.id))
        or (l.record_type = 'customer_people' and l.record_id in (select p.id from public.customer_people p where p.tenant_id = v_tenant and p.customer_id = v_customer.id))
        or (l.record_type = 'attachments' and l.record_id in (select t.id from public.attachments t
                                                              where t.tenant_id = v_tenant and t.customer_id = v_customer.id and t.job_id is null and t.complaint_id is null)))
  ), named as (
    select l.id, l.created_at, l.created_by, l.actor_display_name, l.part, l.record_id,
      case
        when l.action = 'customers.customer.merged' then 'merged'
        when l.action = 'customers.customer.anonymised' then 'anonymised'
        when l.action like '%.created' then 'added'
        when l.action not like '%.updated' or l.new_values ? 'erased_at' then null
        when l.new_values ? 'deleted_at' then case when l.new_values ->> 'deleted_at' is null then 'restored' else 'removed' end
        when l.new_values ? 'removed_at' then 'removed'
        when l.record_type = 'customer_people' and l.new_values ? 'is_active'
          then case when (l.new_values ->> 'is_active')::boolean then 'restored' else 'removed' end
        else 'changed'
      end as what,
      (select jsonb_agg(k.key order by k.key) from jsonb_object_keys(coalesce(l.new_values, '{}')) as k (key)
        where l.action like '%.updated' and k.key in (
          'name', 'mobile', 'alternate_phone', 'gender', 'date_of_birth', 'preferred_branch_id', 'source', 'is_vip',
          'label', 'label_text', 'address_text', 'address_line1', 'address_line2', 'address_line3', 'city', 'state_code', 'country_code',
          'pin_code', 'landmark', 'map_link', 'is_default', 'relation', 'body')) as fields
    from logged l
  ), lines as (
    select n.* from named n
    where n.what is not null and (n.what <> 'changed' or n.fields is not null)
      -- Merging and removing personal details have their own line: the edits they made are not repeated.
      -- Nor is what a new record was given in the moment it was made.
      and (n.what in ('merged', 'anonymised')
           or not exists (select 1 from named o where o.what in ('merged', 'anonymised') and o.created_at = n.created_at))
      and (n.what <> 'changed'
           or not exists (select 1 from named o where o.part = 'customer' and o.what = 'added' and o.created_at = n.created_at))
  )
  select jsonb_build_object(
    'count', (select count(*) from lines),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'at', x.created_at, 'part', x.part, 'what', x.what,
               'fields', case when x.what = 'changed' then x.fields end,
               'name', case when x.part = 'flag' then (select ft.name from public.customer_flags cf
                                                       join public.flag_types ft on ft.tenant_id = cf.tenant_id and ft.id = cf.flag_type_id
                                                       where cf.tenant_id = v_tenant and cf.id = x.record_id) end,
               'by', (select d.full_name from public.staff_directory() d where d.id = x.created_by),
               'is_system', x.created_by is null)
             order by x.created_at desc, x.id)
      from (select l.* from lines l order by l.created_at desc, l.id limit v_limit) x), '[]'))
  into v_changes;

  return jsonb_build_object(
    'created_at', v_customer.created_at,
    'created_by', (select d.full_name from public.staff_directory() d where d.id = v_customer.created_by),
    'orders', v_orders, 'payments', v_pay, 'ratings', v_rate, 'changes', v_changes);
end;
$$;
revoke all on function public.customer_history(uuid, integer) from public, anon;
grant execute on function public.customer_history(uuid, integer) to authenticated, service_role;
