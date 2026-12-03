-- Referrals (Phase 3 step 6): the voucher reward for the new customer (DL-1419, supersedes DL-1407).
-- Vouchers (step 4) are on main now. Like a late-delivery compensation voucher (DL-1431), the voucher
-- is recorded as given when the referral is rewarded and shown on the job; the discount itself is
-- applied by staff like any voucher.

-- The company's chosen voucher is already tied to its own vouchers by the step 3 schema
-- (loyalty_settings foreign key and index on tenant_id, new_customer_voucher_id).

-- A voucher the new customer can really use on a later bill (review B1, DL-1462): switched on, not
-- ended, not a single-use coupon (no code is issued with the reward), and open to everyone or to VIP
-- customers ("New customers" always refuses after the first completed job; "Named" needs the
-- customer added by hand).
create or replace function app.referral_voucher_usable(p_tenant_id uuid, p_voucher_id uuid) returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from public.vouchers v
    where v.tenant_id = p_tenant_id and v.id = p_voucher_id
      and v.is_active and v.valid_to > now() and not v.is_coupon and v.audience in ('everyone', 'vip'));
$$;
revoke execute on function app.referral_voucher_usable(uuid, uuid) from public, anon, authenticated;
grant execute on function app.referral_voucher_usable(uuid, uuid) to service_role;

-- The voucher given with a reward, fixed at that moment (a later settings change never changes it).
alter table public.referrals add column new_customer_voucher_id uuid;
alter table public.referrals
  add constraint referrals_new_customer_voucher_fk
  foreign key (tenant_id, new_customer_voucher_id) references public.vouchers (tenant_id, id) on delete restrict,
  add constraint referrals_voucher_only_rewarded_ck check (new_customer_voucher_id is null or status = 'rewarded');
create index referrals_new_customer_voucher_idx on public.referrals (tenant_id, new_customer_voucher_id);

-- When a referral is rewarded, the company's voucher (if it gives one) is recorded on it. The reward
-- itself is unchanged (app.referral_reward_for_job); this only fills the column on that same update.
create or replace function app.tg_referrals_voucher_reward() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status = 'waiting' and new.status = 'rewarded' then
    -- Nothing is recorded when the chosen voucher was switched off or ended since it was chosen.
    select case when s.new_customer_reward = 'voucher'
                 and app.referral_voucher_usable(new.tenant_id, s.new_customer_voucher_id)
                then s.new_customer_voucher_id end
    into new.new_customer_voucher_id
    from public.loyalty_settings s where s.tenant_id = new.tenant_id;
  elsif new.new_customer_voucher_id is distinct from old.new_customer_voucher_id then
    raise exception 'The voucher given with a referral never changes.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke execute on function app.tg_referrals_voucher_reward() from public, anon, authenticated;

create trigger referrals_voucher_reward before update on public.referrals
  for each row execute function app.tg_referrals_voucher_reward();

create or replace function app.referrals_save_settings(p_args jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller  record;
  v_on      boolean := (p_args ->> 'is_referrals_on')::boolean;
  v_ref_pts numeric;
  v_reward  text := coalesce(p_args ->> 'new_customer_reward', 'none');
  v_new_pts numeric;
  v_voucher uuid;
  v_pay     numeric;
  v_row     public.loyalty_settings;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change referral settings.', '42501');
  end if;
  begin
    v_ref_pts := round((p_args ->> 'referrer_reward_points')::numeric, 2);
    v_new_pts := round(nullif(p_args ->> 'new_customer_reward_points', '')::numeric, 2);
    v_pay := round(nullif(p_args ->> 'promoter_pay_amount', '')::numeric, 2);
  exception when others then
    perform app.jobs_fail('value_invalid', 'Give numbers only.', '22023');
  end;
  if v_on is null or v_ref_pts is null or v_ref_pts < 0 or v_ref_pts > 1000000 then
    perform app.jobs_fail('points_invalid', 'Give the points for the referring customer (0 to 10,00,000).');
  end if;
  if v_reward not in ('none', 'points', 'voucher') then
    perform app.jobs_fail('value_invalid', 'Choose None, Points or Voucher.', '22023');
  end if;
  -- A voucher for the new customer: one of the company's vouchers, like a late-delivery
  -- compensation (DL-1407, superseded by DL-1419).
  if v_reward = 'voucher' then
    begin
      v_voucher := nullif(p_args ->> 'new_customer_voucher_id', '')::uuid;
    exception when others then
      v_voucher := null;
    end;
    if v_voucher is null or not app.referral_voucher_usable(v_caller.tenant_id, v_voucher) then
      perform app.jobs_fail('voucher_invalid', 'Choose one of the company''s vouchers that is switched on, still valid, '
                            'not a single-use coupon, and open to everyone or to VIP customers.');
    end if;
  end if;
  if v_reward = 'points' and (v_new_pts is null or v_new_pts <= 0 or v_new_pts > 1000000) then
    perform app.jobs_fail('new_points_invalid', 'Give the points for the new customer.');
  end if;
  if v_pay is not null and (v_pay < 0 or v_pay > 10000000) then
    perform app.jobs_fail('amount_invalid', 'Give a promoter pay amount of 0 or more.');
  end if;
  insert into public.loyalty_settings (tenant_id) values (v_caller.tenant_id) on conflict (tenant_id) do nothing;
  update public.loyalty_settings s
  set is_referrals_on = v_on, referrer_reward_points = v_ref_pts, new_customer_reward = v_reward,
      new_customer_reward_points = case when v_reward = 'points' then v_new_pts end,
      new_customer_voucher_id = case when v_reward = 'voucher' then v_voucher end,
      promoter_pay_amount = nullif(v_pay, 0)
  where s.tenant_id = v_caller.tenant_id
  returning * into v_row;
  return jsonb_build_object('is_referrals_on', v_row.is_referrals_on, 'referrer_reward_points', v_row.referrer_reward_points,
                            'new_customer_reward', v_row.new_customer_reward,
                            'new_customer_reward_points', v_row.new_customer_reward_points,
                            'new_customer_voucher_id', v_row.new_customer_voucher_id,
                            'promoter_pay_amount', v_row.promoter_pay_amount);
end;
$$;

create or replace function public.referral_for_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_set    public.loyalty_settings;
  v_ref    public.referrals;
  v_name   text;
  v_new    boolean;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or app.current_staff_id() is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_tenant;
  select * into v_ref from public.referrals r
  where r.tenant_id = v_tenant and r.new_customer_id = any (app.referral_family(v_tenant, v_job.customer_id))
  order by r.created_at desc limit 1;
  if v_ref.id is not null then
    if v_ref.referrer_customer_id is not null then
      -- The referring customer's name only for people who may see that customer (DL-1416).
      select case when app.can_view_customer(c.id) then coalesce(c.name, '') end into v_name from public.customers c
      where c.tenant_id = v_tenant and c.id = v_ref.referrer_customer_id;
    else
      select app.referral_promoter_json(p) ->> 'name' into v_name from public.promoters p
      where p.tenant_id = v_tenant and p.id = v_ref.promoter_id;
    end if;
  end if;
  v_new := not app.referral_has_completed_job(v_tenant, v_job.customer_id);
  return jsonb_build_object(
    'is_referrals_on', coalesce(v_set.is_referrals_on, false),
    'can_record', v_ref.id is null and v_new and coalesce(v_set.is_referrals_on, false)
                  and v_job.completed_at is null and v_job.cancelled_at is null and app.jobs_can_edit(v_job),
    'can_cancel', v_ref.status = 'waiting' and coalesce(app.has_permission('loyalty.manage_settings'), false),
    'referral', case when v_ref.id is null then null else jsonb_build_object(
      'id', v_ref.id, 'status', v_ref.status,
      'kind', case when v_ref.referrer_customer_id is not null then 'customer' else 'promoter' end,
      'name', v_name, 'rewarded_at', v_ref.rewarded_at,
      'rewarded_job_number', (select j.job_number from public.jobs j where j.tenant_id = v_tenant and j.id = v_ref.rewarded_job_id),
      'voucher_name', (select v.name from public.vouchers v
                       where v.tenant_id = v_tenant and v.id = v_ref.new_customer_voucher_id),
      -- The sale it was given on was cut to zero (DL-1414): the voucher stays as history, but staff
      -- are told not to apply it (review S1).
      'voucher_taken_back', v_ref.new_customer_voucher_id is not null
                            and app.money_job_invoice_amount(v_tenant, v_ref.rewarded_job_id) <= 0,
      'cancel_reason', case when app.has_permission('loyalty.manage_settings') then v_ref.cancel_reason end) end);
end;
$$;
