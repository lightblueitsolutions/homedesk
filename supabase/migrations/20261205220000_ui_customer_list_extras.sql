-- Prototype layout match, part D: the customer directory's Orders, Points and Member columns.
-- Decisions DL-2200 to DL-2206. Tier C card TC-P3M63-01 (docs/tier-c/p3-m63-customer-list-extras.md).
--
-- One read for one page of the directory (at most 200 customers). It changes nothing and adds no
-- permission. It runs with the function owner's rights so it can sum points without a row-by-row
-- read, and so it checks, itself, every rule the screens already follow:
--   * only the signed-in person's own company, and only the customers they may see (the customers
--     table's own rule: "View customers" full, or the customers of their own jobs);
--   * Orders counts only the orders the person may see (the jobs table's own rule: their queue
--     branches or their own jobs), never pending leads or cancelled orders, and includes the
--     records merged into the customer (as Customer 360 does, DL-063);
--   * Points and Member only for people who may read loyalty (app.can_read_loyalty, the same rule
--     as Customer 360's points panel) while the company's Loyalty module is on. Points also need
--     the company's loyalty points switched on; Member needs at least one active membership package.
--     Otherwise both come back as null and the screen leaves the column or the chip out.

create or replace function public.customer_list_extras(p_customer_ids uuid[]) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_full     boolean;
  v_own      uuid[];
  v_ids      uuid[];
  v_branches uuid[];
  v_my_jobs  uuid[];
  v_loyalty  boolean;
  v_points   boolean;
  v_members  boolean;
  v_today    date;
begin
  if v_tenant is null or p_customer_ids is null then
    return null;
  end if;
  if coalesce(array_length(p_customer_ids, 1), 0) > 200 then
    raise exception 'Ask for at most 200 customers at a time.' using errcode = '22023';
  end if;

  v_full := app.permission_scope('customers.view') = 'full';
  v_own := case when v_full then '{}'::uuid[] else coalesce(app.own_customer_ids(), '{}'::uuid[]) end;
  select coalesce(array_agg(c.id), '{}'::uuid[]) into v_ids
  from public.customers c
  where c.tenant_id = v_tenant and c.id = any (p_customer_ids) and c.status <> 'anonymised'
    and (v_full or c.id = any (v_own));

  v_branches := coalesce(app.queue_branch_ids(), '{}'::uuid[]);
  v_my_jobs := coalesce(app.my_job_ids(), '{}'::uuid[]);
  v_loyalty := coalesce(app.module_on(v_tenant, 'loyalty'), false) and coalesce(app.can_read_loyalty(), false);
  v_points := v_loyalty and exists (select 1 from public.loyalty_settings s
                                    where s.tenant_id = v_tenant and s.is_loyalty_on);
  v_members := v_loyalty and exists (select 1 from public.membership_packages p
                                     where p.tenant_id = v_tenant and p.is_active);
  v_today := app.tenant_today(v_tenant);

  return jsonb_build_object(
    'points_on', v_points,
    'members_on', v_members,
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id,
               'orders', (select count(*) from public.jobs j
                          where j.tenant_id = v_tenant and j.customer_id = any (x.family)
                            and not j.is_pending_lead and j.cancelled_at is null
                            and (j.branch_id = any (v_branches) or j.id = any (v_my_jobs))),
               'points', case when v_points then app.points_balance(v_tenant, x.id) end,
               'is_member', case when v_members then exists (
                              select 1 from public.customer_memberships cm
                              where cm.tenant_id = v_tenant and cm.customer_id = any (x.family)
                                and cm.starts_on <= v_today and cm.ends_on >= v_today) end))
      from (select i.id, app.customer_family_ids(v_tenant, i.id) as family from unnest(v_ids) as i(id)) x),
      '[]'::jsonb));
end;
$$;
comment on function public.customer_list_extras(uuid[]) is
  'Customer directory: orders count, points balance and member flag for one page of customers (at most 200). '
  'Only the caller''s company, only customers and orders they may see; points and member only for loyalty readers '
  'while Loyalty is on (null otherwise). Reads only.';

revoke execute on function public.customer_list_extras(uuid[]) from public, anon;
grant execute on function public.customer_list_extras(uuid[]) to authenticated, service_role;
