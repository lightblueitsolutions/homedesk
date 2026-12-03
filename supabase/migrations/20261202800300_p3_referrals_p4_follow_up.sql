-- Referrals (Phase 3 step 6) follow-up for Phase 4 (DL-1508, DL-1518, DL-1519).
-- The referral migrations (20261201100000, 20261201100100) are numbered before Phase 4, so on the
-- hosted database they run after it. This puts promoter pay lines under the Loyalty module, gives the
-- new company table its write guard, and gives the new Super admin read rule its Support twin.
-- The Loyalty list matches PR 91 (Loyalty-off fix), which owns it: wallet_share_links (PR 84) is named
-- too, and wallets / wallet_entries are not (PR 91 guards prepaid wallets its own way), so PR 77, PR 84
-- and PR 91 land safely in any order.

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
                     'referrals', 'promoters', 'promoter_pay_lines', 'wallet_share_links',
                     -- Free delivery and late compensation are loyalty benefits too (review S2-3).
                     'free_delivery_entitlements', 'compensation_settings', 'compensations', 'urgent_surcharges') then 'loyalty'
    when p_table in ('saved_reports', 'scorecard_settings') then 'insights'
    when p_table in ('appointment_settings', 'appointment_slots') then 'appointments'
  end
$$;

select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();
