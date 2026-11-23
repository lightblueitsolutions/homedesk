-- P3 schema 3/5: rules the database itself keeps, whoever writes (Phase 3 Tier C items 1 and 2).
-- Cards TC-P3M1-01 (schema) and TC-P3M1-03 (SMS credit ledger); decisions DL-900 to DL-919.
--
-- Only the rules that must hold no matter which action writes are here: default rows, ids in toggle
-- lists belonging to the same company, records that are never deleted, append-only records, the
-- SMS credit balance (never below zero, alert at 20% once per top-up), and the forward-only status
-- of SMS messages and one-time codes. Everything else (who may do what, the points and voucher
-- arithmetic, the nightly runs) is built by the step that owns it.

-- ===========================================================================
-- Default rows: company settings, per-workspace compensation settings, per-branch-workspace
-- appointment settings, and the two company lists. Made with the company, workspace or branch
-- workspace, and now for those that exist already.
-- ===========================================================================

create or replace function app.p3_company_defaults(p_tenant_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.sms_settings (tenant_id) values (p_tenant_id) on conflict (tenant_id) do nothing;
  insert into public.loyalty_settings (tenant_id) values (p_tenant_id) on conflict (tenant_id) do nothing;
  insert into public.vip_settings (tenant_id) values (p_tenant_id) on conflict (tenant_id) do nothing;
  insert into public.escalation_settings (tenant_id) values (p_tenant_id) on conflict (tenant_id) do nothing;
  insert into public.retention_settings (tenant_id) values (p_tenant_id) on conflict (tenant_id) do nothing;
  -- Section 10.1 and 13 starting lists (the company can rename, add and switch off entries).
  insert into public.choice_lists (tenant_id, list_key, label, sort_order)
  select p_tenant_id, v.list_key, v.label, v.sort_order
  from (values ('complaint_category', 'Late', 1), ('complaint_category', 'Quality', 2),
               ('complaint_category', 'Staff behaviour', 3), ('complaint_category', 'Billing', 4),
               ('complaint_category', 'Other', 5),
               ('staff_document_type', 'ID proof', 1), ('staff_document_type', 'Driving licence', 2),
               ('staff_document_type', 'Vehicle papers', 3), ('staff_document_type', 'Other', 4)) v (list_key, label, sort_order)
  where not exists (select 1 from public.choice_lists c where c.tenant_id = p_tenant_id and c.list_key = v.list_key);
end;
$$;

create or replace function app.tg_p3_tenant_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.p3_company_defaults(new.tenant_id);
  return null;
end;
$$;

create trigger tenant_settings_p3_defaults after insert on public.tenant_settings
  for each row execute function app.tg_p3_tenant_defaults();

create or replace function app.tg_p3_workspace_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.compensation_settings (tenant_id, workspace_id) values (new.tenant_id, new.id)
  on conflict (tenant_id, workspace_id) do nothing;
  return null;
end;
$$;

create trigger workspaces_p3_defaults after insert on public.workspaces
  for each row execute function app.tg_p3_workspace_defaults();

create or replace function app.tg_p3_branch_workspace_defaults() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.appointment_settings (tenant_id, branch_id, workspace_id) values (new.tenant_id, new.branch_id, new.workspace_id)
  on conflict (tenant_id, branch_id, workspace_id) do nothing;
  return null;
end;
$$;

create trigger branch_workspaces_p3_defaults after insert on public.branch_workspaces
  for each row execute function app.tg_p3_branch_workspace_defaults();

select app.p3_company_defaults(ts.tenant_id) from public.tenant_settings ts;

insert into public.compensation_settings (tenant_id, workspace_id)
select w.tenant_id, w.id from public.workspaces w
on conflict (tenant_id, workspace_id) do nothing;

insert into public.appointment_settings (tenant_id, branch_id, workspace_id)
select bw.tenant_id, bw.branch_id, bw.workspace_id from public.branch_workspaces bw
on conflict (tenant_id, branch_id, workspace_id) do nothing;

-- ===========================================================================
-- Toggle lists store ids (rules store workspace ids, never names). Every id must be a record of
-- the same company, checked whoever writes. Arguments: '<column>=<table>' pairs.
-- ===========================================================================

create or replace function app.tg_p3_ids_in_tenant() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_pair  text;
  v_col   text;
  v_table text;
  v_ids   uuid[];
  v_found integer;
begin
  foreach v_pair in array tg_argv loop
    v_col := split_part(v_pair, '=', 1);
    v_table := split_part(v_pair, '=', 2);
    select coalesce(array_agg(distinct x::uuid), '{}') into v_ids
    from jsonb_array_elements_text(coalesce(to_jsonb(new) -> v_col, '[]'::jsonb)) x;
    if cardinality(v_ids) > 0 then
      execute format('select count(*) from public.%I where tenant_id = $1 and id = any ($2)', v_table)
        into v_found using new.tenant_id, v_ids;
      if v_found <> cardinality(v_ids) then
        raise exception 'A list holds a record that does not belong to this company.' using errcode = '23503';
      end if;
    end if;
  end loop;
  return new;
end;
$$;

create trigger loyalty_settings_ids before insert or update on public.loyalty_settings
  for each row execute function app.tg_p3_ids_in_tenant('no_earn_workspace_ids=workspaces');
create trigger vouchers_ids before insert or update on public.vouchers
  for each row execute function app.tg_p3_ids_in_tenant('workspace_ids=workspaces', 'branch_ids=branches',
                                                         'named_customer_ids=customers', 'apply_role_ids=roles');
create trigger membership_packages_ids before insert or update on public.membership_packages
  for each row execute function app.tg_p3_ids_in_tenant('visit_workspace_ids=workspaces');
create trigger customer_memberships_ids before insert or update on public.customer_memberships
  for each row execute function app.tg_p3_ids_in_tenant('visit_workspace_ids=workspaces');
create trigger free_delivery_ids before insert or update on public.free_delivery_entitlements
  for each row execute function app.tg_p3_ids_in_tenant('workspace_ids=workspaces');
create trigger booking_links_ids before insert or update on public.booking_links
  for each row execute function app.tg_p3_ids_in_tenant('workspace_ids=workspaces');
create trigger announcements_ids before insert or update on public.announcements
  for each row execute function app.tg_p3_ids_in_tenant('branch_ids=branches', 'role_ids=roles');

-- ===========================================================================
-- Never deleted: settings rows (a missing row must never silently mean "no rule") and business
-- records (removed or ended by a field, never by deletion). The row a settings record belongs to
-- never changes.
-- ===========================================================================

do $$
declare
  t text;
begin
  foreach t in array array[
    'sms_settings', 'sms_log', 'sms_otps', 'loyalty_settings', 'vouchers', 'voucher_codes', 'vip_settings',
    'membership_packages', 'customer_memberships', 'promoters', 'referrals', 'free_delivery_entitlements',
    'compensation_settings', 'compensations', 'booking_links', 'booking_requests', 'appointment_settings',
    'appointment_slots', 'choice_lists', 'complaints', 'escalation_settings', 'announcements', 'staff_documents',
    'offline_conflicts', 'retention_settings']
  loop
    execute format('create trigger %I before delete on public.%I for each row execute function app.tg_p2_refuse_delete()',
                   t || '_refuse_delete', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function app.tg_refuse_change()',
                   t || '_refuse_truncate', t);
  end loop;
end;
$$;

-- Columns that never change once a row exists. Arguments: the column names.
create or replace function app.tg_p3_frozen() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_col text;
begin
  foreach v_col in array tg_argv loop
    if (to_jsonb(new) -> v_col) is distinct from (to_jsonb(old) -> v_col) then
      raise exception 'This part of the record cannot change (%).', v_col using errcode = '42501';
    end if;
  end loop;
  return new;
end;
$$;

create trigger compensation_settings_frozen before update on public.compensation_settings
  for each row execute function app.tg_p3_frozen('workspace_id');
create trigger appointment_settings_frozen before update on public.appointment_settings
  for each row execute function app.tg_p3_frozen('branch_id', 'workspace_id');
create trigger choice_lists_frozen before update on public.choice_lists
  for each row execute function app.tg_p3_frozen('list_key');
-- A sold package keeps its terms; only the end date moves (by an Owner extension, step 5).
create trigger customer_memberships_frozen before update on public.customer_memberships
  for each row execute function app.tg_p3_frozen('branch_id', 'customer_id', 'package_id', 'visit_workspace_ids', 'visits',
                                                 'prepaid_amount', 'price_amount', 'starts_on', 'request_key');
create trigger referrals_frozen before update on public.referrals
  for each row execute function app.tg_p3_frozen('new_customer_id', 'referrer_customer_id', 'promoter_id', 'first_job_id');
create trigger booking_requests_frozen before update on public.booking_requests
  for each row execute function app.tg_p3_frozen('branch_id', 'booking_link_id', 'mobile', 'request_key', 'ip_address');
create trigger staff_documents_frozen before update on public.staff_documents
  for each row execute function app.tg_p3_frozen('staff_id', 'storage_path');
create trigger offline_conflicts_frozen before update on public.offline_conflicts
  for each row execute function app.tg_p3_frozen('job_id', 'client_change_id', 'overwritten_value', 'winning_value',
                                                 'changed_offline_at', 'synced_at');
create trigger compensations_frozen before update on public.compensations
  for each row execute function app.tg_p3_frozen('job_id', 'customer_id', 'kind', 'points', 'voucher_id', 'late_minutes');

-- A coupon code belongs to one voucher for good, and a used code stays used.
create or replace function app.tg_voucher_codes_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.code is distinct from old.code or new.voucher_id is distinct from old.voucher_id then
    raise exception 'A coupon code cannot change.' using errcode = '42501';
  end if;
  if old.used_at is not null and new.used_at is distinct from old.used_at then
    raise exception 'A used coupon code stays used.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger voucher_codes_guard before update on public.voucher_codes
  for each row execute function app.tg_voucher_codes_guard();

-- ===========================================================================
-- Append-only records: points, voucher uses, membership movements, complaint history, read
-- receipts, document views and the SMS credit ledger.
-- ===========================================================================

do $$
declare
  t text;
begin
  foreach t in array array['point_entries', 'voucher_uses', 'membership_entries', 'complaint_updates',
                           'announcement_reads', 'document_views', 'sms_credit_entries']
  loop
    execute format('create trigger %I before update or delete on public.%I for each row execute function app.tg_refuse_change()',
                   t || '_refuse_change', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function app.tg_refuse_change()',
                   t || '_refuse_truncate', t);
  end loop;
end;
$$;

-- ===========================================================================
-- SMS (section 3.2). The balance is the sum of the credit entries, never below zero; it changes only
-- by adding an entry. A top-up resets the 20% alert; the first "used" entry that brings the balance
-- to 20% of the last top-up or below sends the Owners a bell (and push) once.
-- ===========================================================================

create or replace function app.tg_sms_credit_entries_apply() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set   public.sms_settings%rowtype;
  v_after integer;
  v_owner uuid;
begin
  select * into v_set from public.sms_settings where tenant_id = new.tenant_id for update;
  if not found then
    raise exception 'This company has no SMS settings.' using errcode = '23503';
  end if;
  v_after := v_set.balance_credits + new.signed_credits;
  if v_after < 0 then
    raise exception 'SMS credits finished.' using errcode = '23514', hint = 'sms_no_credits';
  end if;

  perform set_config('app.sms_balance_writer', 'on', true);
  update public.sms_settings
  set balance_credits = v_after,
      last_top_up_credits = case when new.entry_kind = 'top_up' then new.credits else last_top_up_credits end,
      low_alert_sent_at = case
        when new.entry_kind = 'top_up' then null
        when new.entry_kind = 'used' and low_alert_sent_at is null and last_top_up_credits > 0
             and v_after * 5 <= last_top_up_credits then now()
        else low_alert_sent_at end
  where id = v_set.id;
  perform set_config('app.sms_balance_writer', '', true);

  if new.entry_kind = 'used' and v_set.low_alert_sent_at is null and v_set.last_top_up_credits > 0
     and v_after * 5 <= v_set.last_top_up_credits then
    for v_owner in
      select sp.id from public.staff_profiles sp
      join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
      where sp.tenant_id = new.tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
    loop
      perform app.notify(new.tenant_id, v_owner, 'messaging.sms_credits_low',
                         jsonb_build_object('balance', v_after, 'last_top_up', v_set.last_top_up_credits),
                         'sms_settings', v_set.id, '/settings/sms');
    end loop;
  end if;
  return null;
end;
$$;

-- After insert, so the stored signed amount is known; an error here undoes the entry too.
create trigger sms_credit_entries_apply after insert on public.sms_credit_entries
  for each row execute function app.tg_sms_credit_entries_apply();

-- SMS settings: the balance and alert fields change only through a credit entry; a new row starts at
-- zero.
create or replace function app.tg_sms_settings_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.balance_credits := 0;
    new.last_top_up_credits := 0;
    new.low_alert_sent_at := null;
    return new;
  end if;
  if (new.balance_credits, new.last_top_up_credits, new.low_alert_sent_at)
       is distinct from (old.balance_credits, old.last_top_up_credits, old.low_alert_sent_at)
     and current_setting('app.sms_balance_writer', true) is distinct from 'on' then
    raise exception 'SMS credits change only by adding a credit entry.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger sms_settings_guard before insert or update on public.sms_settings
  for each row execute function app.tg_sms_settings_guard();

-- An SMS goes from queued to sent or failed, once. Only the gateway's answer may be filled in.
create or replace function app.tg_sms_log_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (to_jsonb(new) - array['status', 'provider', 'provider_message_id', 'failure_code', 'sent_at', 'updated_at'])
       is distinct from (to_jsonb(old) - array['status', 'provider', 'provider_message_id', 'failure_code', 'sent_at', 'updated_at']) then
    raise exception 'Only the result of an SMS can be recorded.' using errcode = '42501';
  end if;
  if old.status <> 'queued' and (new.status, new.provider, new.provider_message_id, new.failure_code, new.sent_at)
       is distinct from (old.status, old.provider, old.provider_message_id, old.failure_code, old.sent_at) then
    raise exception 'The result of an SMS is recorded once.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger sms_log_guard before update on public.sms_log
  for each row execute function app.tg_sms_log_guard();

-- A one-time code: only its try count (up, never down), its check time and use time (each once) and
-- its SMS change.
create or replace function app.tg_sms_otps_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (to_jsonb(new) - array['tries', 'verified_at', 'consumed_at', 'sms_log_id', 'updated_at'])
       is distinct from (to_jsonb(old) - array['tries', 'verified_at', 'consumed_at', 'sms_log_id', 'updated_at']) then
    raise exception 'A one-time code cannot change.' using errcode = '42501';
  end if;
  if new.tries < old.tries or (old.verified_at is not null and new.verified_at is distinct from old.verified_at)
     or (old.consumed_at is not null and new.consumed_at is distinct from old.consumed_at)
     or (old.sms_log_id is not null and new.sms_log_id is distinct from old.sms_log_id) then
    raise exception 'A one-time code cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger sms_otps_guard before update on public.sms_otps
  for each row execute function app.tg_sms_otps_guard();

-- The platform SMS list has no company: its own small stamp trigger.
create or replace function app.tg_sms_templates_stamp() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    new.updated_at := null;
  else
    new.created_at := old.created_at;
    new.created_by_user_id := old.created_by_user_id;
    new.updated_at := now();
    -- The registered text and its DLT id never change: a new text is a new row (the old one is
    -- switched off), so the log always shows what was really sent.
    if (new.event_key, new.language, new.dlt_template_id, new.body)
         is distinct from (old.event_key, old.language, old.dlt_template_id, old.body) then
      raise exception 'A registered SMS text cannot change. Add the new text and switch the old one off.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger sms_templates_stamp before insert or update on public.sms_templates
  for each row execute function app.tg_sms_templates_stamp();
create trigger sms_templates_refuse_delete before delete on public.sms_templates
  for each row execute function app.tg_p2_refuse_delete();

-- ===========================================================================
-- Row defaults (created_at, created_by, frozen tenant) and the activity log. Free text that may hold
-- personal details is logged as [hidden]; codes and mobiles too.
-- ===========================================================================

do $$
declare
  r record;
begin
  for r in
    select * from (values
      -- table, has updated_at, activity action ('' = no row log), hidden columns
      ('sms_settings', true, 'messaging.sms_settings', ''),
      ('sms_log', true, '', ''),
      ('sms_credit_entries', false, 'messaging.sms_credits', 'note'),
      ('sms_otps', true, '', ''),
      ('loyalty_settings', true, 'loyalty.settings', ''),
      ('point_entries', false, 'loyalty.points', 'reason'),
      ('vouchers', true, 'loyalty.voucher', ''),
      ('voucher_codes', true, '', ''),
      ('voucher_uses', false, 'loyalty.voucher_use', 'reason'),
      ('vip_settings', true, 'customers.vip_settings', ''),
      ('membership_packages', true, 'loyalty.membership_package', ''),
      ('customer_memberships', true, 'loyalty.membership', ''),
      ('membership_entries', false, 'loyalty.membership_entry', 'reason'),
      ('promoters', true, 'loyalty.promoter', 'name,mobile'),
      ('referrals', true, 'loyalty.referral', ''),
      ('free_delivery_entitlements', true, 'customers.free_delivery', 'reason,removed_reason'),
      ('compensation_settings', true, 'loyalty.compensation_settings', ''),
      ('compensations', true, 'loyalty.compensation', 'decline_reason'),
      ('booking_links', true, 'jobs.booking_link', 'link_code'),
      ('booking_requests', true, '', ''),
      ('appointment_settings', true, 'jobs.appointment_settings', ''),
      ('appointment_slots', true, '', ''),
      ('choice_lists', true, 'access.choice_list', ''),
      ('complaints', true, 'jobs.complaint', 'description,resolution_note'),
      ('complaint_updates', false, '', ''),
      ('escalation_settings', true, 'jobs.escalation_settings', ''),
      ('announcements', true, 'messaging.announcement', 'message'),
      ('announcement_reads', false, '', ''),
      ('branch_pincodes', true, 'access.branch_pincode', ''),
      ('photo_checklist_items', true, 'jobs.photo_checklist_item', ''),
      ('staff_documents', true, 'access.staff_document', 'storage_path,document_number'),
      ('document_views', false, '', ''),
      ('offline_conflicts', true, '', ''),
      ('retention_settings', true, 'platform.retention_settings', '')
    ) v (t, upd, act, hidden)
  loop
    if r.upd then
      execute format('create trigger %I before insert or update on public.%I for each row execute function app.tg_row_defaults()',
                     r.t || '_row_defaults', r.t);
    else
      execute format('create trigger %I before insert on public.%I for each row execute function app.tg_row_defaults(%L)',
                     r.t || '_row_defaults', r.t, 'no_updated_at');
    end if;
    if r.act <> '' then
      execute format('create trigger %I after insert%s on public.%I for each row execute function app.tg_activity_log(%L%s)',
                     r.t || '_activity', case when r.upd then ' or update' else '' end, r.t, r.act,
                     case when r.hidden <> '' then format(', %L', r.hidden) else '' end);
    end if;
  end loop;
end;
$$;
-- Not logged row by row (high volume, or the step logs a summary itself): SMS messages and codes
-- (their credits are logged), coupon codes (the voucher is), booking requests (the job is), slots,
-- complaint history (the complaint is), read receipts, document views (they ARE a log) and offline
-- conflicts (the review is logged by step 15).

revoke execute on function app.p3_company_defaults(uuid), app.tg_p3_tenant_defaults(), app.tg_p3_workspace_defaults(),
  app.tg_p3_branch_workspace_defaults(), app.tg_p3_ids_in_tenant(), app.tg_p3_frozen(), app.tg_voucher_codes_guard(),
  app.tg_sms_credit_entries_apply(), app.tg_sms_settings_guard(), app.tg_sms_log_guard(), app.tg_sms_otps_guard(),
  app.tg_sms_templates_stamp()
from public, anon;
grant execute on function app.tg_p3_tenant_defaults(), app.tg_p3_workspace_defaults(),
  app.tg_p3_branch_workspace_defaults(), app.tg_p3_ids_in_tenant(), app.tg_p3_frozen(), app.tg_voucher_codes_guard(),
  app.tg_sms_credit_entries_apply(), app.tg_sms_settings_guard(), app.tg_sms_log_guard(), app.tg_sms_otps_guard(),
  app.tg_sms_templates_stamp()
to authenticated, service_role;
revoke execute on function app.p3_company_defaults(uuid) from authenticated;
grant execute on function app.p3_company_defaults(uuid) to service_role;
