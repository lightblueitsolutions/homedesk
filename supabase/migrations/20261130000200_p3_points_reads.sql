-- P3 step 3, loyalty points 3/3: reads for the screens. Decisions DL-937.
--
-- Each read checks, itself, who is asking; a person without the right gets nothing (null), never
-- another company's rows.

-- A customer's points: balance (may be below zero), what can be spent today, live batches with
-- what is left and their expiry, what expires in the next 7 days, and the newest 50 entries.
-- For people who read loyalty (Customer 360, payment desk, loyalty managers).
create or replace function public.points_customer(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date;
begin
  if v_tenant is null or not coalesce(app.can_read_loyalty(), false)
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    return null;
  end if;
  v_today := app.tenant_today(v_tenant);
  return jsonb_build_object(
    'balance', app.points_balance(v_tenant, p_customer_id),
    'available', app.points_available(v_tenant, p_customer_id),
    'batches', coalesce((
      select jsonb_agg(jsonb_build_object('id', b.batch_id, 'kind', b.entry_kind, 'points', b.points,
                                          'left', b.left_points, 'expires_on', b.expires_on,
                                          'created_at', b.created_at)
                       order by b.expires_on nulls last, b.created_at)
      from app.points_batches(v_tenant, p_customer_id) b
      where b.left_points <> 0 and (b.expires_on is null or b.expires_on >= v_today)), '[]'::jsonb),
    'expiring', (
      select jsonb_build_object('points', sum(b.left_points), 'on', min(b.expires_on))
      from app.points_batches(v_tenant, p_customer_id) b
      where b.left_points > 0 and b.expires_on between v_today and v_today + 7
      having sum(b.left_points) > 0),
    'entries', coalesce((
      select jsonb_agg(x.j order by x.created_at desc)
      from (select e.created_at,
                   jsonb_build_object('id', e.id, 'kind', e.entry_kind, 'points', e.signed_points,
                                      'expires_on', e.expires_on, 'reason', e.reason, 'created_at', e.created_at,
                                      'job_id', e.job_id, 'job_number', j.job_number) as j
            from public.point_entries e
            left join public.jobs j on j.tenant_id = e.tenant_id and j.id = e.job_id
            where e.tenant_id = v_tenant
              and e.customer_id = any (app.customer_family_ids(v_tenant, p_customer_id))
            order by e.created_at desc, e.id desc
            limit 50) x), '[]'::jsonb));
end;
$$;

-- What the payment panel needs to offer "Use points" on a job: whether loyalty is on, whether this
-- person may use points here, what the customer can spend, the minimum, whether a code can be sent
-- (else whether this person is a manager who may use them without one), the customer's masked
-- number, and the job's bill's points lines with what is left of each.
create or replace function public.points_for_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_set    public.loyalty_settings;
  v_mobile text;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or not (app.can_see_branch(v_job.branch_id) or v_job.id = any (app.my_job_ids())) then
    return null;
  end if;
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_tenant;
  if not coalesce(v_set.is_loyalty_on, false) then
    return jsonb_build_object('is_on', false);
  end if;
  if not app.points_may_redeem(v_job) then
    return jsonb_build_object('is_on', true, 'may_use', false);
  end if;
  select c.mobile into v_mobile from public.customers c where c.tenant_id = v_tenant and c.id = v_job.customer_id;
  return jsonb_build_object(
    'is_on', true,
    'may_use', true,
    'available', app.points_available(v_tenant, v_job.customer_id),
    'min_redeem', v_set.min_redeem_points,
    'can_send_code', app.sms_can_send(v_tenant, 'otp_points_redeem'),
    'is_manager', app.points_is_manager(v_job),
    'is_number_pending', v_job.is_number_pending,
    'mobile_masked', case when v_mobile is null then null
                          else left(v_mobile, greatest(char_length(v_mobile) - 7, 0)) || '•••••' || right(v_mobile, 2) end,
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'left', app.points_line_left(p),
                                          'created_at', p.created_at) order by p.created_at)
      from public.payments p
      join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
      where p.tenant_id = v_tenant and p.bill_id = coalesce(v_job.trip_id, v_job.id) and p.kind = 'final'
        and m.base_key = 'loyalty_points'), '[]'::jsonb));
end;
$$;

-- Phase 2's Pay Later card, unchanged but for one line: a settlement is never paid in points
-- (the Loyalty Points mode is now switched on with loyalty, DL-927).
create or replace function public.pay_later_customer(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_customer uuid;
  v_status   text;
  v_family   uuid[];
  v_wallet   public.wallets;
  v_settings public.tenant_settings;
  v_oldest   record;
  v_limit    numeric;
  v_branches uuid[];
begin
  if v_tenant is null or v_me is null or not coalesce(app.can_read_wallets(), false) then
    return null;
  end if;
  v_customer := app.pay_later_active_customer(v_tenant, p_customer_id);
  select c.status into v_status from public.customers c where c.tenant_id = v_tenant and c.id = v_customer;
  if v_status is null then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, v_customer);
  select * into v_wallet from public.wallets w where w.tenant_id = v_tenant and w.customer_id = v_customer;
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_tenant;
  select * into v_oldest from app.pay_later_oldest_unpaid(v_tenant, v_customer);
  v_limit := coalesce(v_wallet.pay_later_limit_amount, v_settings.pay_later_default_limit_amount, 0);
  -- Branches where this person may take a settlement: "Record payments" in full, branches they see.
  v_branches := case when app.permission_scope('money.record_payment') = 'full'
                     then app.visible_branch_ids() else '{}'::uuid[] end;
  return jsonb_build_object(
    'customer_id', v_customer,
    'is_on', coalesce(v_settings.is_pay_later_on, false),
    'is_active_customer', v_status = 'active',
    'balance', coalesce(v_wallet.pay_later_balance_amount, 0),
    'own_limit', v_wallet.pay_later_limit_amount,
    'default_limit', coalesce(v_settings.pay_later_default_limit_amount, 0),
    'limit', v_limit,
    'available', greatest(v_limit - coalesce(v_wallet.pay_later_balance_amount, 0), 0),
    'oldest_unpaid_at', v_oldest.oldest_at,
    'last_reminder_at', v_wallet.last_reminder_at,
    'last_reminder_by', (select s.full_name from public.staff_profiles s
                         where s.tenant_id = v_tenant and s.id = v_wallet.last_reminder_by),
    'entries', coalesce((
      select jsonb_agg(x.e order by x.created_at desc, x.id desc)
      from (
        select e.created_at, e.id,
               jsonb_build_object('id', e.id, 'kind', e.entry_kind, 'amount', e.amount, 'signed_amount', e.signed_amount,
                                  'job_id', e.job_id, 'job_number', j.job_number, 'mode_name', m.name,
                                  'reason', e.reason, 'override_reason', e.override_reason, 'is_over_limit', e.is_over_limit,
                                  'payment_id', e.payment_id, 'branch_name', b.name, 'business_date', e.business_date,
                                  'created_at', e.created_at, 'created_by_name', s.full_name) as e
        from public.wallet_entries e
        left join public.jobs j on j.tenant_id = e.tenant_id and j.id = e.job_id
        left join public.payments p on p.tenant_id = e.tenant_id and p.id = e.payment_id
        left join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
        left join public.branches b on b.tenant_id = e.tenant_id and b.id = e.branch_id
        left join public.staff_profiles s on s.tenant_id = e.tenant_id and s.id = e.created_by
        where e.tenant_id = v_tenant and e.customer_id = any (v_family)
        order by e.created_at desc, e.id desc
        limit 200
      ) x), '[]'),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b
                          where b.tenant_id = v_tenant and b.is_active and b.id = any (v_branches)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_tenant and m.is_active and not m.is_locked
                         and m.base_key is distinct from 'pay_later'
                         and m.base_key is distinct from 'loyalty_points'), '[]'),
    -- Colleagues who may have collected it in the field, per branch (their cash in hand).
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'branch_id', sb.branch_id) order by s.full_name)
                            from public.staff_branches sb
                            join public.staff_profiles s on s.tenant_id = sb.tenant_id and s.id = sb.staff_id
                            where sb.tenant_id = v_tenant and sb.is_active and s.status = 'active'
                              and sb.branch_id = any (v_branches) and s.id <> v_me), '[]'),
    'can', jsonb_build_object(
      'set_limit', v_status = 'active' and coalesce(app.has_permission('money.set_pay_later_limits'), false),
      'settle', v_status = 'active' and cardinality(v_branches) > 0
                and coalesce(v_wallet.pay_later_balance_amount, 0) > 0 and v_oldest.job_id is not null,
      'write_off', v_status = 'active' and coalesce(app.is_owner(), false)
                   and coalesce(v_wallet.pay_later_balance_amount, 0) > 0,
      'remind', v_status = 'active' and coalesce(v_wallet.pay_later_balance_amount, 0) > 0
                and (select c.mobile from public.customers c where c.tenant_id = v_tenant and c.id = v_customer) is not null)
  );
end;
$$;

revoke execute on function public.points_customer(uuid), public.points_for_job(uuid) from public, anon;
grant execute on function public.points_customer(uuid), public.points_for_job(uuid) to authenticated, service_role;
