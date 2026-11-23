-- P3 schema 4/5: row level security and rights for the Phase 3 tables. Tier C (tenant separation,
-- permissions, compliance). Card TC-P3M1-02; decisions DL-900 to DL-919.
--
-- Writing: signed-in users and the server key have NO direct insert, update or delete right on any
-- Phase 3 table. Every change goes through the reviewed actions each step builds behind its
-- server-only door, which checks the person's permission and branch inside.
--
-- Reading: own company only (the super admin sees every company, accepted risk). Each policy works
-- out the signed-in person's rights ONCE per query ("(select ...)"), never once per row.

-- Who reads customers' points, vouchers used, memberships and referrals: people who see every
-- customer in full (the desk, on Customer 360 and at payment), plus anyone who may redeem points or
-- sell memberships, plus the loyalty and voucher managers. Field staff with "own customers" only
-- do not read the ledgers directly; the redeem action shows them what they need.
create or replace function app.can_read_loyalty() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.permission_scope('customers.view') = 'full'
      or app.permission_scope('loyalty.redeem_points') = 'full'
      or app.has_permission('loyalty.sell_membership')
      or app.has_permission('loyalty.manage_settings')
      or app.has_permission('loyalty.manage_vouchers')
$$;

comment on function app.can_read_loyalty() is
  'True when the signed-in person may read points, voucher uses, memberships and referrals of their company. Use once per query.';

revoke execute on function app.can_read_loyalty() from public, anon;
grant execute on function app.can_read_loyalty() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Row level security on, every right taken away, then read-only for signed-in users.
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array[
    'sms_templates', 'sms_settings', 'sms_log', 'sms_credit_entries', 'sms_otps', 'loyalty_settings', 'point_entries',
    'vouchers', 'voucher_codes', 'voucher_uses', 'vip_settings', 'membership_packages', 'customer_memberships',
    'membership_entries', 'promoters', 'referrals', 'free_delivery_entitlements', 'compensation_settings', 'compensations',
    'booking_links', 'booking_requests', 'appointment_settings', 'appointment_slots', 'choice_lists', 'complaints',
    'complaint_updates', 'escalation_settings', 'announcements', 'announcement_reads', 'branch_pincodes',
    'photo_checklist_items', 'staff_documents', 'document_views', 'offline_conflicts', 'retention_settings']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on public.%I to authenticated, service_role', t);
  end loop;
end;
$$;

-- One-time codes: the code's hash is never readable by anyone signed in (column right withheld).
revoke select on public.sms_otps from authenticated;
grant select (id, tenant_id, purpose, mobile, expires_at, tries, verified_at, consumed_at, job_id, customer_id, sms_log_id, request_key,
              created_at, created_by, updated_at)
  on public.sms_otps to authenticated;

-- ---------------------------------------------------------------------------
-- SMS. The platform list: super admin only. A company's balance, ledger, messages and codes: its
-- Owner (and the super admin). Other staff learn only "SMS can be sent or not" through the sending
-- steps, never the numbers.
-- ---------------------------------------------------------------------------

create policy sms_templates_select on public.sms_templates for select to authenticated
  using ((select app.is_super_admin()));

create policy sms_settings_select on public.sms_settings for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

create policy sms_log_select on public.sms_log for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

create policy sms_credit_entries_select on public.sms_credit_entries for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

create policy sms_otps_select on public.sms_otps for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Company-wide settings and lists every staff member of the company reads (screens show or hide
-- features by them): loyalty, VIP, compensation, appointments, escalation, the two lists, pin codes
-- and photo checklists, membership packages and vouchers (not their coupon codes).
-- Promoters (outside people's names and mobiles): the loyalty readers only (review N3 of PR 57).
-- Retention settings: the Owner.
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['loyalty_settings', 'vip_settings', 'compensation_settings', 'appointment_settings',
                           'escalation_settings', 'choice_lists', 'branch_pincodes', 'photo_checklist_items',
                           'membership_packages', 'vouchers']
  loop
    execute format($p$create policy %I on public.%I for select to authenticated
      using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()))$p$, t || '_select', t);
  end loop;
end;
$$;

create policy promoters_select on public.promoters for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_loyalty()))
         or (select app.is_super_admin()));

create policy retention_settings_select on public.retention_settings for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- Coupon codes are like cash: only voucher managers.
create policy voucher_codes_select on public.voucher_codes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('loyalty.manage_vouchers')))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Customer ledgers: points, voucher uses, memberships, referrals (a customer belongs to the whole
-- company).
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['point_entries', 'voucher_uses', 'customer_memberships', 'membership_entries', 'referrals']
  loop
    execute format($p$create policy %I on public.%I for select to authenticated
      using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_loyalty()))
             or (select app.is_super_admin()))$p$, t || '_select', t);
  end loop;
end;
$$;

-- Free delivery shows on the customer card and at first entry: those who see every customer (not field
-- staff limited to their own customers, review N3 of PR 57) and those who manage it.
create policy free_delivery_entitlements_select on public.free_delivery_entitlements for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((select app.permission_scope('customers.view')) = 'full'
               or (select app.has_permission('customers.manage_free_delivery'))))
         or (select app.is_super_admin()));

-- Compensations: the desk of the branch and those who approve them.
create policy compensations_select on public.compensations for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.branch_ids_with('loyalty.approve_compensation'))::uuid[])
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Booking link and appointments: staff of the branch.
-- ---------------------------------------------------------------------------

create policy booking_links_select on public.booking_links for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

create policy booking_requests_select on public.booking_requests for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[]))
         or (select app.is_super_admin()));

create policy appointment_slots_select on public.appointment_slots for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Complaints: complaint managers of the branch, the person it is assigned to and its creator.
-- ---------------------------------------------------------------------------

create policy complaints_select on public.complaints for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (assigned_staff_id = (select app.current_staff_id())
               or created_by = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.manage_complaints'))::uuid[])))
         or (select app.is_super_admin()));

create policy complaint_updates_select on public.complaint_updates for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and complaint_id in (select c.id from public.complaints c))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Announcements: the people they are addressed to (empty list = everyone), their sender and anyone
-- who may send announcements. Read receipts: the reader, and those who see the sender's list.
-- ---------------------------------------------------------------------------

create policy announcements_select on public.announcements for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or (select app.has_permission('messaging.send_announcements'))
               or ((branch_ids = '{}' or branch_ids && (select app.visible_branch_ids())::uuid[])
                   and (role_ids = '{}' or role_ids @> array[(select app.current_role_id())]))))
         or (select app.is_super_admin()));

create policy announcement_reads_select on public.announcement_reads for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or (select app.has_permission('messaging.send_announcements'))
               or announcement_id in (select a.id from public.announcements a where a.created_by = (select app.current_staff_id()))))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Staff documents (compliance, section 13): only the Owner and roles with "View staff documents".
-- Every opening of a file is logged by the step 12 action; the list itself is shown only to them.
-- ---------------------------------------------------------------------------

create policy staff_documents_select on public.staff_documents for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.view_staff_documents')))
         or (select app.is_super_admin()));

create policy document_views_select on public.document_views for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.view_staff_documents')))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Offline conflicts: the person whose change was overwritten, and the desk of the branch.
-- ---------------------------------------------------------------------------

create policy offline_conflicts_select on public.offline_conflicts for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])))
         or (select app.is_super_admin()));
