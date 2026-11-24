-- P3 step 5, membership packages and prepaid balance 3/3: reads for the screens. Decisions DL-995 to DL-997.
--
-- Each read checks, itself, who is asking; a person without the right gets nothing (null), never
-- another company's rows. The shared wallet page reads through a server-only function that takes
-- the link's code and returns only what the page shows.

-- One sold package as the screens show it.
create or replace function app.membership_json(p_m public.customer_memberships) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p_m.id, 'name', p.name, 'starts_on', p_m.starts_on, 'ends_on', p_m.ends_on,
    'is_live', app.membership_is_live(p_m),
    'is_expired', exists (select 1 from public.membership_entries e where e.tenant_id = p_m.tenant_id
                          and e.membership_id = p_m.id and e.entry_kind = 'expired')
                  or app.tenant_today(p_m.tenant_id) > p_m.ends_on,
    'visits', p_m.visits,
    'visits_left', case when p_m.visits is not null then app.membership_visits_left(p_m.tenant_id, p_m.id) end,
    'prepaid_amount', p_m.prepaid_amount,
    'prepaid_left', case when p_m.prepaid_amount is not null then app.prepaid_left(p_m.tenant_id, p_m.id) end,
    'price', p_m.price_amount,
    'workspaces', coalesce((select jsonb_agg(w.display_name order by w.sort_order, w.display_name) from public.workspaces w
                            where w.tenant_id = p_m.tenant_id and w.id = any (p_m.visit_workspace_ids)), '[]'::jsonb))
  from public.membership_packages p where p.tenant_id = p_m.tenant_id and p.id = p_m.package_id
$$;

-- Settings, Membership packages: every package for those who manage them; the active ones for sellers.
create or replace function public.membership_packages_list() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_manage boolean := coalesce(app.has_permission('loyalty.manage_settings'), false);
begin
  if v_tenant is null or not (v_manage or coalesce(app.has_permission('loyalty.sell_membership'), false)) then
    return null;
  end if;
  return jsonb_build_object(
    'may_manage', v_manage,
    'packages', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'name', p.name, 'kind', p.kind, 'visit_workspace_ids', to_jsonb(p.visit_workspace_ids),
               'visits', p.visits, 'prepaid_amount', p.prepaid_amount, 'price', p.price_amount,
               'valid_days', p.valid_days, 'is_active', p.is_active,
               'sold', (select count(*) from public.customer_memberships cm where cm.tenant_id = p.tenant_id
                        and cm.package_id = p.id))
             order by p.is_active desc, p.name)
      from public.membership_packages p
      where p.tenant_id = v_tenant and (v_manage or p.is_active)), '[]'::jsonb),
    'workspaces', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name)
      from public.workspaces w where w.tenant_id = v_tenant), '[]'::jsonb));
end;
$$;

-- Customer 360, Memberships and prepaid balance: the packages sold to the customer (and the records
-- merged into it), the prepaid balance, and what this person may do: sell (with the packages, the
-- branches and the modes a sale can be paid in), extend (Owner), share the wallet.
create or replace function public.customer_memberships_read(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_family uuid[];
  v_sell   boolean := coalesce(app.has_permission('loyalty.sell_membership'), false);
begin
  if v_tenant is null or not coalesce(app.can_read_loyalty(), false)
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, p_customer_id);
  return jsonb_build_object(
    'prepaid_balance', coalesce((select sum(w.prepaid_balance_amount) from public.wallets w
                                 where w.tenant_id = v_tenant and w.customer_id = any (v_family)), 0),
    'memberships', coalesce((
      select jsonb_agg(app.membership_json(cm) order by cm.ends_on desc, cm.created_at desc)
      from public.customer_memberships cm where cm.tenant_id = v_tenant and cm.customer_id = any (v_family)), '[]'::jsonb),
    'may_sell', v_sell,
    'may_extend', coalesce(app.is_owner(), false),
    'may_share', true,
    'packages', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind, 'visits', p.visits,
                                          'prepaid_amount', p.prepaid_amount, 'price', p.price_amount,
                                          'valid_days', p.valid_days) order by p.name)
      from public.membership_packages p where p.tenant_id = v_tenant and p.is_active), '[]'::jsonb) else '[]'::jsonb end,
    'modes', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.sort_order, m.name)
      from public.payment_modes m
      where m.tenant_id = v_tenant and m.is_active and not m.is_locked
        and m.base_key is distinct from 'pay_later' and m.base_key is distinct from 'loyalty_points'
        and m.base_key is distinct from 'prepaid_balance'), '[]'::jsonb) else '[]'::jsonb end,
    'branches', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
      from public.branches b where b.tenant_id = v_tenant and b.id = any (app.visible_branch_ids())), '[]'::jsonb)
      else '[]'::jsonb end);
end;
$$;

-- The job sheet's "Use membership visit": the visit on this job (if any), the packages that cover
-- it, and whether this person may change it (the job is Completed and they record its payments).
create or replace function public.memberships_for_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_on     uuid;
  v_cover  jsonb;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or not (app.can_see_branch(v_job.branch_id) or v_job.id = any (app.my_job_ids()))
     or v_job.customer_id is null then
    return null;
  end if;
  v_on := app.membership_visit_on_job(v_tenant, v_job.id);
  select coalesce(jsonb_agg(app.membership_json(cm) order by cm.ends_on, cm.created_at), '[]'::jsonb) into v_cover
  from public.customer_memberships cm
  where cm.tenant_id = v_tenant and cm.customer_id = any (app.customer_family_ids(v_tenant, v_job.customer_id))
    and v_job.workspace_id = any (cm.visit_workspace_ids) and app.membership_is_live(cm);
  if v_on is null and jsonb_array_length(v_cover) = 0 then
    return null;
  end if;
  return jsonb_build_object(
    'is_completed', v_job.completed_at is not null and v_job.cancelled_at is null,
    'may_change', app.money_may_record(v_job),
    'on_job', case when v_on is null then null
                   else (select app.membership_json(cm) from public.customer_memberships cm
                         where cm.tenant_id = v_tenant and cm.id = v_on) end,
    'covering', v_cover);
end;
$$;

-- The shared wallet page (server only, no one signed in): the customer's points, prepaid balance,
-- Pay Later balance and limit, membership visits left and free delivery, for a live link. Nothing else.
create or replace function public.wallet_shared(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_link   public.wallet_share_links;
  v_cust   public.customers;
  v_family uuid[];
  v_wallet record;
  v_today  date;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{40,64}$' then
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.wallet_share_links l where l.token_hash = app.auth_hash_token(p_token);
  if v_link.id is null then
    return jsonb_build_object('state', 'not_found');
  end if;
  if v_link.expires_at <= now() then
    return jsonb_build_object('state', 'expired');
  end if;
  select * into v_cust from public.customers c where c.tenant_id = v_link.tenant_id and c.id = v_link.customer_id;
  if v_cust.status = 'merged' then
    select * into v_cust from public.customers c where c.tenant_id = v_link.tenant_id and c.id = v_cust.merged_into_customer_id;
  end if;
  if v_cust.status is distinct from 'active' then
    return jsonb_build_object('state', 'not_found');
  end if;
  v_family := app.customer_family_ids(v_link.tenant_id, v_cust.id);
  v_today := app.tenant_today(v_link.tenant_id);
  select sum(w.pay_later_balance_amount) as owed, sum(w.prepaid_balance_amount) as prepaid,
         max(w.pay_later_limit_amount) filter (where w.customer_id = v_cust.id) as lim
    into v_wallet
  from public.wallets w where w.tenant_id = v_link.tenant_id and w.customer_id = any (v_family);
  return jsonb_build_object(
    'state', 'ok',
    'company', (select coalesce(t.display_name, t.legal_name) from public.tenants t where t.id = v_link.tenant_id),
    'currency', (select ts.currency_code from public.tenant_settings ts where ts.tenant_id = v_link.tenant_id),
    'name', split_part(btrim(coalesce(v_cust.name, '')), ' ', 1),
    'expires_at', v_link.expires_at,
    'points', case when coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = v_link.tenant_id), false)
                   then jsonb_build_object(
                     'available', app.points_available(v_link.tenant_id, v_cust.id),
                     'batches', coalesce((
                       select jsonb_agg(jsonb_build_object('points', b.left_points, 'expires_on', b.expires_on)
                                        order by b.expires_on nulls last)
                       from app.points_batches(v_link.tenant_id, v_cust.id) b
                       where b.left_points > 0 and (b.expires_on is null or b.expires_on >= v_today)), '[]'::jsonb)) end,
    'prepaid_balance', coalesce(v_wallet.prepaid, 0),
    'pay_later', case when coalesce((select ts.is_pay_later_on from public.tenant_settings ts
                                     where ts.tenant_id = v_link.tenant_id), false)
                      then jsonb_build_object(
                        'owed', coalesce(v_wallet.owed, 0),
                        'limit', coalesce(v_wallet.lim, (select ts.pay_later_default_limit_amount from public.tenant_settings ts
                                                         where ts.tenant_id = v_link.tenant_id))) end,
    'memberships', coalesce((
      select jsonb_agg(jsonb_build_object('name', x ->> 'name', 'ends_on', x -> 'ends_on', 'visits_left', x -> 'visits_left',
                                          'prepaid_left', x -> 'prepaid_left', 'workspaces', x -> 'workspaces')
                       order by x ->> 'ends_on')
      from (select app.membership_json(cm) as x from public.customer_memberships cm
            where cm.tenant_id = v_link.tenant_id and cm.customer_id = any (v_family) and app.membership_is_live(cm)) s),
      '[]'::jsonb),
    'free_delivery_until', (select max(f.ends_at) from public.free_delivery_entitlements f
                            where f.tenant_id = v_link.tenant_id and f.customer_id = any (v_family)
                              and f.removed_at is null and f.ends_at > now()));
end;
$$;

revoke execute on function app.membership_json(public.customer_memberships) from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.membership_packages_list(), public.customer_memberships_read(uuid),
  public.memberships_for_job(uuid) from public, anon;
grant execute on function public.membership_packages_list(), public.customer_memberships_read(uuid),
  public.memberships_for_job(uuid) to authenticated, service_role;

revoke execute on function public.wallet_shared(text) from public, anon, authenticated;
grant execute on function public.wallet_shared(text) to service_role;
