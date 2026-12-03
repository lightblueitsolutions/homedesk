-- Phase 3 steps 5 and 16 after Phase 4 (PR 75): the follow-up docs/hosted-sandbox.md asks for when a
-- pull request with migrations numbered below 20261202500000 / 20261202800000 lands after Phase 4.
-- On the hosted database the membership migrations run after Phase 4 (out of order), so:
--   * the new company table wallet_share_links gets its write guard and joins Loyalty (DL-1518, DL-1519);
--   * the Super admin read rules of the new tables get their Support twins (DL-1508);
--   * the nightly membership expiry skips companies with Loyalty off or not Active (DL-1519, rule 3);
--   * the customer's wallet page answers not_found for a paused company or with Loyalty off (DL-1521, rule 4).
-- Every statement is safe to run again, so a fresh local reset (where Phase 4 runs last) gives the same result.

-- 1. Which company tables belong to a switchable module. Kept identical to the list in the Loyalty-off
--    follow-ups (20261203500000, PR 91), which owns it: wallets and wallet_entries belong to Money
--    (Pay Later; DL-1844), and promoter_pay_lines and wallet_share_links are Loyalty. Every migration
--    that redefines this list must carry the same names, so any landing order gives the same result.
create or replace function app.p4_table_module(p_table text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_table in ('leads', 'lead_calls') then 'leads'
    when p_table in ('recurring_plans', 'recurring_plan_calls', 'recurring_plan_changes',
                     'recurring_incentive_overrides') then 'recurring_orders'
    when p_table in ('loyalty_settings', 'point_entries', 'vouchers', 'voucher_codes', 'voucher_uses',
                     'vip_settings', 'membership_packages', 'customer_memberships', 'membership_entries',
                     'wallet_share_links', 'referrals', 'promoters', 'promoter_pay_lines',
                     -- Free delivery and late compensation are loyalty benefits too (review S2-3).
                     'free_delivery_entitlements', 'compensation_settings', 'compensations', 'urgent_surcharges') then 'loyalty'
    when p_table in ('saved_reports', 'scorecard_settings') then 'insights'
    when p_table in ('appointment_settings', 'appointment_slots') then 'appointments'
  end
$$;

-- 2. Nightly expiry of unused visits and balances: as 20261130500000, plus only companies with
--    Loyalty on and Active. Nothing expires while the module is off or the company is paused.
create or replace function app.run_membership_expiry() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_m      public.customer_memberships;
  v_left   numeric;
  v_wallet uuid;
  v_n      integer := 0;
begin
  for v_m in
    select cm.* from public.customer_memberships cm
    where cm.ends_on < app.tenant_today(cm.tenant_id)
      and app.module_on(cm.tenant_id, 'loyalty') and app.tenant_status(cm.tenant_id) = 'active'
      and (not exists (select 1 from public.membership_entries e where e.tenant_id = cm.tenant_id
                       and e.membership_id = cm.id and e.entry_kind = 'expired')
           or (cm.prepaid_amount is not null and app.prepaid_left(cm.tenant_id, cm.id) > 0))
    order by cm.tenant_id, cm.id
  loop
    perform app.prepaid_lock(v_m.tenant_id, v_m.customer_id);
    perform set_config('app.membership_writer', 'on', true);
    if not exists (select 1 from public.membership_entries e where e.tenant_id = v_m.tenant_id
                   and e.membership_id = v_m.id and e.entry_kind = 'expired') then
      insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, request_key, created_by)
      values (v_m.tenant_id, v_m.branch_id, v_m.id, 'expired',
              nullif(greatest(coalesce(app.membership_visits_left(v_m.tenant_id, v_m.id), 0), 0), 0),
              md5('membership-expired:' || v_m.id::text)::uuid, v_m.created_by);
    end if;
    perform set_config('app.membership_writer', '', true);
    v_left := case when v_m.prepaid_amount is null then 0 else app.prepaid_left(v_m.tenant_id, v_m.id) end;
    if v_left > 0 then
      select w.id into v_wallet from public.wallets w where w.tenant_id = v_m.tenant_id and w.customer_id = v_m.customer_id;
      insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount,
                                         customer_membership_id, reason, business_date, request_key, created_by)
      values (v_m.tenant_id, v_m.branch_id, v_wallet, v_m.customer_id, 'prepaid', 'prepaid_expire', v_left, v_m.id,
              'Package ended', app.money_open_date(v_m.tenant_id, v_m.branch_id), gen_random_uuid(), v_m.created_by);
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke execute on function app.run_membership_expiry() from public, anon, authenticated;

-- 3. The customer's wallet page: a thin wrapper, as Phase 4 did for the tracking and rating pages
--    (rule 5: later changes redefine app.p4_wallet_shared_inner, never the public name).
do $$
begin
  if to_regprocedure('app.p4_wallet_shared_inner(text)') is null then
    alter function public.wallet_shared(text) rename to p4_wallet_shared_inner;
    alter function public.p4_wallet_shared_inner(text) set schema app;
  end if;
end;
$$;
revoke execute on function app.p4_wallet_shared_inner(text) from public, anon, authenticated, service_role;

create or replace function public.wallet_shared(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
begin
  if p_token is not null and p_token ~ '^[A-Za-z0-9_-]{40,64}$' then
    select l.tenant_id into v_tenant from public.wallet_share_links l where l.token_hash = app.auth_hash_token(p_token);
    if v_tenant is not null and (app.tenant_paused(v_tenant) or not app.module_on(v_tenant, 'loyalty')) then
      return jsonb_build_object('state', 'not_found');
    end if;
  end if;
  return app.p4_wallet_shared_inner(p_token);
end;
$$;
revoke execute on function public.wallet_shared(text) from public, anon, authenticated;
grant execute on function public.wallet_shared(text) to service_role;

-- Prepaid money already paid stays usable while Loyalty is off (DL-1741): spending it, correcting that
-- line and giving it back are Money movements. The prepaid wallet guard in 20261203500000 (PR 91)
-- follows Loyalty only for prepaid_credit and prepaid_expire entries.

-- 4. Write guards on every company table that has none yet, and Support twins for new read rules.
select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();
