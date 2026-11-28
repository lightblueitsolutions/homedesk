-- P3 step 4, vouchers, coupons, flash sales and VIP 3/3: reads for the screens. Decisions DL-942, DL-986.
--
-- Each read checks, itself, who is asking; a person without the right gets nothing (null), never
-- another company's rows.

-- What the job card needs to offer a voucher: the voucher on the job now (if any), the vouchers this
-- person may pick for this job right now (open, for this workspace, branch and customer, within their
-- use limits), whether any typed-code voucher exists for them, and whether points block a voucher.
-- "Automatic" vouchers come pre-selected; staff still tap once (DL-942).
create or replace function public.vouchers_for_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_use    public.voucher_uses;
  v_family uuid[];
  v_fees   record;
  v_points boolean;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or not (app.can_see_branch(v_job.branch_id) or v_job.id = any (app.my_job_ids())) then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, v_job.customer_id);
  v_use := app.voucher_live_use(v_tenant, v_job.id);
  select * into v_fees from app.money_bill_totals(v_tenant, coalesce(v_job.trip_id, v_job.id));
  v_points := not coalesce((select s.is_voucher_with_points from public.loyalty_settings s where s.tenant_id = v_tenant), false)
              and app.points_paid_on_bill(v_tenant, coalesce(v_job.trip_id, v_job.id)) > 0;
  return jsonb_build_object(
    'is_open', v_job.completed_at is null and v_job.cancelled_at is null,
    'is_vip', app.customer_is_vip(v_tenant, v_job.customer_id),
    'delivery_fee', coalesce(v_fees.delivery_fee_amount, 0),
    'points_block', v_points,
    'use', case when v_use.id is null then null else (
      select jsonb_build_object('id', v_use.id, 'voucher_id', v.id, 'name', v.name, 'kind', v.kind,
                                'discount', v_use.discount_amount, 'created_at', v_use.created_at,
                                'by', (select sp.full_name from public.staff_profiles sp
                                       where sp.tenant_id = v_tenant and sp.id = v_use.created_by),
                                'is_coupon', v_use.voucher_code_id is not null,
                                'may_remove', app.voucher_may_apply(v) or coalesce(app.has_permission('loyalty.manage_vouchers'), false))
      from public.vouchers v where v.tenant_id = v_tenant and v.id = v_use.voucher_id) end,
    'has_code_vouchers', exists (
      select 1 from public.vouchers v
      where v.tenant_id = v_tenant and v.is_active and v.how_applied = 'code' and now() < v.valid_to
        and app.voucher_may_apply(v)),
    'vouchers', coalesce((
      select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'kind', v.kind, 'value', v.value_amount,
                                          'max_discount', v.max_discount_amount, 'min_invoice', v.min_invoice_amount,
                                          'audience', v.audience, 'valid_to', v.valid_to,
                                          'is_flash', v.weekdays is not null or v.time_from is not null,
                                          'time_to', v.time_to,
                                          'budget_left', v.budget_amount - t.discount_amount,
                                          'is_automatic', v.how_applied = 'automatic')
                       order by (v.how_applied = 'automatic') desc, v.valid_to, v.name)
      from public.vouchers v
      cross join lateral app.voucher_totals(v.tenant_id, v.id, v_family) t
      where v.tenant_id = v_tenant and v.how_applied in ('staff_picks', 'automatic')
        and app.voucher_may_apply(v)
        and app.voucher_open_now(v) is null
        and app.voucher_fits_job(v, v_job) is null
        and (v.uses_limit is null or t.uses < v.uses_limit)
        and (v.per_customer_limit is null or t.customer_uses < v.per_customer_limit)
        -- A flat amount that no longer fits the budget is not offered (a percentage is checked on apply).
        and (v.budget_amount is null
             or t.discount_amount + case when v.kind = 'flat_off' then v.value_amount else 0.01 end <= v.budget_amount)),
      '[]'::jsonb));
end;
$$;

-- The voucher list for voucher managers: each voucher with how much it was used, the discount given
-- against its budget, and its coupon codes made and used.
create or replace function public.voucher_list() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.has_permission('loyalty.manage_vouchers'), false) then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', v.id, 'name', v.name, 'kind', v.kind, 'value', v.value_amount,
             'max_discount', v.max_discount_amount, 'min_invoice', v.min_invoice_amount,
             'workspace_ids', to_jsonb(v.workspace_ids), 'branch_ids', to_jsonb(v.branch_ids),
             'audience', v.audience, 'named_customer_ids', to_jsonb(v.named_customer_ids),
             'how_applied', v.how_applied, 'code', v.code, 'is_coupon', v.is_coupon,
             'valid_from', v.valid_from, 'valid_to', v.valid_to,
             'weekdays', to_jsonb(v.weekdays), 'time_from', v.time_from, 'time_to', v.time_to,
             'budget', v.budget_amount, 'uses_limit', v.uses_limit, 'per_customer_limit', v.per_customer_limit,
             'apply_role_ids', to_jsonb(v.apply_role_ids), 'is_active', v.is_active,
             'is_used', t.uses > 0 or exists (select 1 from public.voucher_uses u
                                             where u.tenant_id = v.tenant_id and u.voucher_id = v.id),
             'uses', t.uses, 'discount_given', t.discount_amount,
             'coupons_made', (select count(*) from public.voucher_codes c where c.tenant_id = v.tenant_id and c.voucher_id = v.id),
             'coupons_used', (select count(*) from public.voucher_codes c
                              where c.tenant_id = v.tenant_id and c.voucher_id = v.id and c.used_at is not null),
             'created_at', v.created_at)
           order by v.is_active desc, v.valid_to desc, v.name)
    from public.vouchers v
    cross join lateral app.voucher_totals(v.tenant_id, v.id, null) t
    where v.tenant_id = v_tenant), '[]'::jsonb);
end;
$$;

-- A coupon voucher's codes, for the download (voucher managers only, like the table itself).
create or replace function public.voucher_coupon_codes(p_voucher_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not coalesce(app.has_permission('loyalty.manage_vouchers'), false)
     or not exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.id = p_voucher_id) then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('code', c.code, 'used_at', c.used_at, 'created_at', c.created_at)
                     order by c.created_at, c.code)
    from public.voucher_codes c where c.tenant_id = v_tenant and c.voucher_id = p_voucher_id), '[]'::jsonb);
end;
$$;

revoke execute on function public.vouchers_for_job(uuid), public.voucher_list(), public.voucher_coupon_codes(uuid)
  from public, anon;
grant execute on function public.vouchers_for_job(uuid), public.voucher_list(), public.voucher_coupon_codes(uuid)
  to authenticated, service_role;
