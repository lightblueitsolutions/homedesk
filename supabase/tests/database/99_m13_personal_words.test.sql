-- "Remove personal details" reaches every place (DL-6046, card TC-P22M13-14). Every table that can hold a person's name,
-- number or free words is named here: a new one, or a new column of words, turns this test red until somebody says what
-- happens to it when the person is removed.
begin;
\ir _fixtures.psql

select plan(45);

-- ======================================================================== the list
create temp table words as
select n.nspname || '.' || c.relname as tab, case when n.nspname = 'public' then '' else n.nspname || '.' end || c.relname || '.' || a.attname as col
from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace join pg_type t on t.oid=a.atttypid
where c.relkind in ('r','p') and n.nspname in ('public','app','app_auth','booking_private','field_private','locate_private') and a.attnum>0 and not a.attisdropped
and (t.typname in ('text','varchar','jsonb','json','_text'))
and not exists (select 1 from pg_constraint k where k.conrelid=c.oid and k.contype='c' and k.conkey=array[a.attnum] and pg_get_constraintdef(k.oid) ~ '= ANY \(ARRAY\[')
and not exists (select 1 from pg_constraint k where k.conrelid=c.oid and k.contype='f' and a.attnum = any(k.conkey))
;
create function pg_temp.list(p text) returns setof text language sql as $$ select x from regexp_split_to_table(p, '\s+') x where x <> '' $$;
-- Words about a person: they go.
create temp table gone as select x as col from pg_temp.list($$
  attachments.delete_reason attachments.file_name booking_requests.mobile booking_requests.pin_code compensations.decline_reason
  complaint_updates.note complaints.description complaints.resolution_note customer_addresses.address_line1 customer_addresses.address_line2
  customer_addresses.address_line3 customer_addresses.address_text customer_addresses.city customer_addresses.delete_reason
  customer_addresses.label_text customer_addresses.landmark customer_addresses.map_link customer_addresses.pin_code
  customer_addresses.state_code customer_flags.remove_reason customer_notes.body customer_notes.delete_reason customer_people.name
  customer_people.relation customers.alternate_phone customers.mobile customers.name follow_up_items.note free_delivery_entitlements.reason
  free_delivery_entitlements.removed_reason job_custom_values.delete_reason job_custom_values.value_text job_notes.body
  job_notes.delete_reason job_stage_history.reason_text job_value_changes.new_value job_value_changes.old_value job_value_changes.reason
  jobs.cancel_reason_text jobs.defer_offer jobs.defer_reason_text jobs.location_link jobs.needs_text jobs.proof_note jobs.redo_reason
  jobs.requested_window jobs.verification_note lead_calls.note lead_calls.reason leads.area_text leads.closed_reason leads.mobile leads.name
  leads.notes leads.pin_code next_step_answers.declined_reason_text notifications.params offline_changes.payload
  offline_conflicts.overwritten_value offline_conflicts.winning_value ratings.comment recurring_plan_calls.reason_text
  recurring_plan_changes.reason recurring_plan_dates.reason recurring_plans.approval_note recurring_plans.declined_reason_text
  recurring_plans.end_reason recurring_plans.needs_text recycle_bin.delete_reason referrals.cancel_reason booking_private.sessions.mobile sms_log.body_shown
  sms_log.to_mobile sms_otps.mobile
$$) x;
-- Money and points: only ever added to, never changed (the page says that payments stay).
create temp table money as select x as col from pg_temp.list($$
  cash_limit_overrides.reason delivery_fees.reason driver_payouts.calculation driver_payouts.override_reason driver_payouts.reason
  incentive_lines.calc incentive_lines.correct_reason incentive_lines.reject_reason incentive_lines.settle_note invoice_rows.invoice_number
  invoice_rows.reason membership_entries.reason payments.reason payments.reference point_entries.reason promoter_pay_lines.reject_reason
  promoter_pay_lines.settle_note reconciliation_rows.hint_value reconciliation_rows.homedesk_number reconciliation_rows.invoice_number
  reconciliation_rows.orders recurring_incentive_overrides.reason short_payments.reason urgent_surcharges.reason voucher_uses.reason
  wallet_entries.override_reason wallet_entries.reason
$$) x;
-- Keys, numbers of our own and names of settings on a record that belongs to a person: no words about them.
create temp table codes as select x as col from pg_temp.list($$
  attachments.storage_path booking_requests.refused_reason complaint_updates.from_status complaint_updates.to_status
  complaints.complaint_number file_removals.bucket file_removals.last_error file_removals.storage_path follow_up_items.dedupe_key
  follow_up_items.outcome job_stage_history.reason jobs.job_number leads.campaign_name message_log.template_name notifications.event_key
  notifications.link_path notifications.record_type offline_changes.outcome_key booking_private.photos.storage_path plan_modules.module_key
  recurring_plan_changes.details sms_log.event_key sms_log.failure_code sms_log.provider
  sms_log.provider_message_id sms_otps.code_hash subscription_terms.plan_name tenant_subscriptions.removal_reason
  wallet_share_links.token_hash
$$) x;
-- Tables that belong to the company, its staff or HomeDesk itself, not to a customer. The activity log hides words when
-- it writes them; files of reports and of the company's download end by themselves when a person is removed.
create temp table others as select x as tab from pg_temp.list($$
  app.backup_files app.backup_runs app.cash_handover_codes app.company_export_lists app.company_export_stores app.job_expectations
  app.job_failures app.job_notices app.p4_storage_removals app.p4_support_folds app.recurring_runs app.report_columns app.report_file_parts
  app.report_file_rows app.report_file_runs app.reports app_auth.ai_auth_codes app_auth.ai_clients app_auth.ai_connections app_auth.ai_grants
  app_auth.ai_rate app_auth.ai_tokens app_auth.backup_codes app_auth.console_accounts app_auth.console_backup_codes app_auth.console_codes
  app_auth.console_failures app_auth.console_locks app_auth.console_outbox app_auth.console_refusals app_auth.console_requests
  app_auth.console_sessions app_auth.console_setup_links app_auth.credentials app_auth.one_time_links app_auth.platform_links
  app_auth.platform_logins app_auth.role_two_factor app_auth.sessions app_auth.sign_in_codes app_auth.totp app_auth.trusted_devices public.activity_log
  public.activity_log_chain public.activity_log_chain_checks public.announcements public.branch_holidays public.branch_pincodes
  public.branches public.cash_handovers public.choice_lists public.day_closes public.demo_refresh_days public.demo_sandboxes
  public.export_jobs public.external_drivers public.flag_types public.incentive_disputes public.incentive_rules public.job_cancel_categories
  public.landing_pages public.membership_packages public.message_templates public.next_step_rules public.notification_outbox
  public.notification_rules public.notification_templates public.payment_modes public.payment_profiles public.permission_keys
  public.photo_checklist_items public.pincode_centres public.plans public.platform_activity_log public.platform_admins public.product_identity
  public.promoters public.push_subscriptions public.quick_entry_buttons public.reconciliation_uploads public.region_countries
  public.region_states public.request_keys public.retired_org_ids public.retired_user_numbers public.roles public.saved_reports
  public.sms_credit_entries public.sms_price public.sms_price_defaults public.sms_templates public.staff_documents public.staff_profiles
  public.subscription_payments public.tenant_module_overrides public.tenant_settings public.tenant_setup public.tenant_status_history
  public.tenants public.transport_options public.vehicles public.voucher_codes public.vouchers public.workspace_custom_fields
  public.workspace_stages public.workspace_upload_rules public.workspaces
$$) x;
select is((select string_agg(w.col, ' ' order by w.col) from words w
           where w.tab not in (select tab from others) and w.col not in (select col from gone union all select col from money union all select col from codes)),
  null, 'every column that can hold words about a customer is in one of the lists');
select is((select string_agg(x.col, ' ' order by x.col) from (select col from gone union all select col from money union all select col from codes) x
           where x.col not in (select col from words)), null, 'and the lists name nothing that is not there');
select is((select string_agg(o.tab, ' ' order by o.tab) from others o where o.tab not in (select tab from words)), null, 'nor do the other tables');

-- ======================================================================== one person in every place
\set cust '''d7e00000-0000-4000-8000-000000000001'''
\set old '''d7e00000-0000-4000-8000-000000000002'''
\set other '''d7e00000-0000-4000-8000-000000000003'''
create function pg_temp.put(p_table text, p_row jsonb) returns uuid language plpgsql as $$
declare v_row jsonb := jsonb_build_object('id', gen_random_uuid(), 'tenant_id', 'd1000000-0000-4000-8000-000000000000') || p_row; v_cols text; v_schema text := 'public';
begin
  if p_table = 'sessions' then v_schema := 'booking_private'; end if;
  if exists (select 1 from information_schema.columns c where c.table_schema = v_schema and c.table_name = p_table and c.column_name = 'request_key') then
    v_row := jsonb_build_object('request_key', gen_random_uuid()) || v_row;
  end if;
  if not v_row ? 'branch_id' and exists (select 1 from information_schema.columns c where c.table_schema = v_schema and c.table_name = p_table and c.column_name = 'branch_id') then
    v_row := v_row || jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001');
  end if;
  select string_agg(quote_ident(k), ', ') into v_cols from jsonb_object_keys(v_row) k;
  execute format('insert into %I.%I (%s) select %s from jsonb_populate_record(null::%I.%I, $1)', v_schema, p_table, v_cols, v_cols, v_schema, p_table) using v_row;
  return (v_row ->> 'id')::uuid;
end;
$$;
-- What these records hang on besides the person (a link, a template, a rule) is not what this test is about.
do $$ declare k record; begin
  for k in select c.conrelid::regclass as tab, c.conname from pg_constraint c where c.contype = 'f' and c.connamespace in ('public'::regnamespace, 'booking_private'::regnamespace)
             and c.confrelid::regclass::text ~ '(booking_links|next_step_rules|sms_templates|complaint_categories|choice_lists|rating_links|workspace_custom_fields|sms_otps)$' loop
    execute format('alter table %s drop constraint %I', k.tab, k.conname);
  end loop;
end $$;
insert into public.customers (id, tenant_id, mobile, alternate_phone, name, source) values
  (:cust, :tenant_a, '+919812345670', '+919812345671', 'Zyxmark Person', 'import'),
  (:other, :tenant_a, '+919812345679', null, 'Somebody else', 'import');
insert into public.customers (id, tenant_id, mobile, name, source) values (:old, :tenant_a, '+919812345672', 'Zyxmark Before', 'import');
-- Three orders: one done, one cancelled of the merged record, one still open; and one of another customer.
create function pg_temp.order_for(p_number text, p_customer uuid) returns uuid language sql as $$
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', p_number, p_customer,
          app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'For Zyxmark', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003') returning id $$;
select pg_temp.order_for('PD-996001', :cust) as done \gset
select pg_temp.order_for('PD-996002', :old) as called_off \gset
select pg_temp.order_for('PD-996003', :cust) as still_open \gset
select pg_temp.order_for('PD-996004', :other) as others_order \gset
set local session_replication_role = replica;
update public.customers set status = 'merged', merged_into_customer_id = :cust, merged_at = now(), merged_by = :a_owner where id = :old;
update public.jobs set completed_at = now(), completed_by = :a_owner, stage_id = (select id from public.workspace_stages where workspace_id = jobs.workspace_id and tag = 'completed' limit 1),
  requested_window = 'When Zyxmark is home', proof_note = 'Given to Zyxmark', verification_note = 'Zyxmark called', defer_reason = 'other', defer_reason_text = 'Zyxmark asked', defer_offer = 'Zyxmark offer',
  location_link = 'https://maps.google.com/?q=Zyxmark' where id = :'done';
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'other', cancel_reason_text = 'Zyxmark moved', order_source = 'redo', redo_of_job_id = :'done', redo_reason = 'Zyxmark not happy',
  stage_id = (select id from public.workspace_stages where workspace_id = jobs.workspace_id and tag = 'cancelled' limit 1) where id = :'called_off';
select pg_temp.put('customer_addresses', jsonb_build_object('customer_id', :cust, 'address_text', 'Zyxmark House', 'address_line1', 'Zyxmark House', 'address_line2', 'Zyxmark', 'address_line3', 'Zyxmark', 'label_text', 'Zyxmark', 'map_link', 'https://maps.google.com/?q=Zyxmark', 'pin_code', '682001', 'city', 'Zyxmark', 'country_code', 'IN', 'state_code', 'IN-KL', 'landmark', 'Zyxmark', 'delete_reason', 'Zyxmark'));
select pg_temp.put('customer_people', jsonb_build_object('customer_id', :cust, 'name', 'Zyxmark Child', 'relation', 'Zyxmark'));
select pg_temp.put('customer_notes', jsonb_build_object('customer_id', :old, 'body', 'Zyxmark', 'delete_reason', 'Zyxmark'));
select pg_temp.put('customer_flags', jsonb_build_object('customer_id', :cust, 'flag_type_id', (select id from public.flag_types where tenant_id = :tenant_a limit 1), 'removed_at', now(), 'remove_reason', 'Zyxmark'));
select pg_temp.put('attachments', jsonb_build_object('customer_id', :cust, 'job_id', :'done', 'purpose', 'job_photo', 'storage_path', 'd1000000-0000-4000-8000-000000000000/customers/d7e00000-0000-4000-8000-000000000001/d7e00000-0000-4000-8000-000000000009.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 9, 'file_name', 'Zyxmark.jpg', 'delete_reason', 'Zyxmark'));
select pg_temp.put('recycle_bin', jsonb_build_object('customer_id', :cust, 'record_table', 'customer_notes', 'record_id', gen_random_uuid(), 'deleted_at', now(), 'delete_reason', 'Zyxmark'));
select pg_temp.put('leads', jsonb_build_object('owner_staff_id', :a_reception, 'mobile', '+919812345670', 'name', 'Zyxmark', 'area_text', 'Zyxmark', 'pin_code', '682001', 'notes', 'Zyxmark', 'customer_id', :cust,
  'status', 'converted', 'converted_job_id', :'done', 'converted_at', now(), 'closed_reason', 'Zyxmark')) as lead \gset
select pg_temp.put('leads', jsonb_build_object('owner_staff_id', :a_reception, 'mobile', '+919812345672', 'name', 'Zyxmark', 'notes', 'Zyxmark')) as lead_open \gset
select pg_temp.put('leads', jsonb_build_object('owner_staff_id', :a_reception, 'mobile', '+919812345670', 'name', 'Shares the phone', 'customer_id', :other)) as lead_other \gset
select pg_temp.put('lead_calls', jsonb_build_object('lead_id', :'lead', 'outcome', 'not_interested', 'reason', 'Zyxmark', 'note', 'Zyxmark', 'created_by', :a_reception)) as call \gset
select pg_temp.put('follow_up_items', jsonb_build_object('customer_id', :cust, 'kind', 'win_back', 'due_at', now(), 'dedupe_key', 'words:1', 'note', 'Zyxmark', 'status', 'done', 'done_at', now(), 'done_by', :a_owner)) as item \gset
select pg_temp.put('booking_requests', jsonb_build_object('customer_id', :cust, 'booking_link_id', gen_random_uuid(), 'workspace_id', 'd1a00000-0000-4000-8000-000000000001', 'requested_on', current_date, 'mobile', '+919812345670', 'pin_code', '682001', 'ip_address', '203.0.113.9')) as booking \gset
select pg_temp.put('sessions', jsonb_build_object('booking_link_id', gen_random_uuid(), 'mobile', '+919812345670', 'otp_id', gen_random_uuid(), 'token_hash', '\x' || repeat('01', 32), 'expires_at', now() + interval '1 hour'));
select pg_temp.put('sms_log', jsonb_build_object('customer_id', :cust, 'template_id', gen_random_uuid(), 'event_key', 'rating_link', 'to_mobile', '+919812345670', 'body_shown', 'Hello Zyxmark', 'segments', 1, 'credits', 1)) as sms \gset
select pg_temp.put('sms_log', jsonb_build_object('template_id', gen_random_uuid(), 'event_key', 'rating_link', 'to_mobile', '+919812345672', 'body_shown', 'Hello Zyxmark', 'segments', 1, 'credits', 1));
select pg_temp.put('sms_otps', jsonb_build_object('mobile', '+919812345670', 'purpose', 'booking', 'code_hash', repeat('a', 64), 'expires_at', now() + interval '5 minutes'));
select pg_temp.put('notifications', jsonb_build_object('recipient_staff_id', :a_owner, 'event_key', 'customers.free_delivery_ending', 'record_type', 'customers', 'record_id', :cust, 'params', '{"customer": "Zyxmark Person", "ends_on": "2027-01-01"}'::jsonb)) as told \gset
select pg_temp.put('complaints', jsonb_build_object('customer_id', :cust, 'complaint_number', 'CP-990001', 'category_id', gen_random_uuid(), 'description', 'Zyxmark waited', 'assigned_staff_id', :a_owner, 'status', 'resolved', 'resolution_note', 'Zyxmark is happy')) as complaint \gset
select pg_temp.put('complaint_updates', jsonb_build_object('complaint_id', :'complaint', 'update_kind', 'note', 'note', 'Zyxmark'));
select pg_temp.put('ratings', jsonb_build_object('job_id', :'done', 'rating_link_id', gen_random_uuid(), 'workspace_type', 'product_delivery', 'product_stars', 2, 'driver_stars', 3, 'comment', 'I am Zyxmark')) as rating \gset
select pg_temp.put('job_custom_values', jsonb_build_object('job_id', :'done', 'field_id', gen_random_uuid(), 'value_text', 'Zyxmark', 'delete_reason', 'Zyxmark'));
select pg_temp.put('job_custom_values', jsonb_build_object('job_id', :'called_off', 'field_id', gen_random_uuid(), 'value_number', 9812345670));
select pg_temp.put('job_notes', jsonb_build_object('job_id', :'done', 'body', 'Zyxmark', 'delete_reason', 'Zyxmark'));
select pg_temp.put('job_value_changes', jsonb_build_object('job_id', :'done', 'what', 'needs_text', 'old_value', 'Zyxmark', 'new_value', 'Zyxmark', 'reason', 'Zyxmark'));
select pg_temp.put('job_stage_history', jsonb_build_object('job_id', :'done', 'event', 'moved', 'reason_text', 'Zyxmark'));
select pg_temp.put('offline_changes', jsonb_build_object('job_id', :'done', 'client_change_id', gen_random_uuid(), 'change_kind', 'note', 'payload', '{"body": "Zyxmark"}'::jsonb, 'changed_offline_at', now(), 'outcome', 'applied', 'created_by', :a_field1));
select pg_temp.put('offline_conflicts', jsonb_build_object('job_id', :'done', 'client_change_id', gen_random_uuid(), 'change_kind', 'note', 'overwritten_value', '{"body": "Zyxmark"}'::jsonb, 'winning_value', '{"body": "Zyxmark"}'::jsonb, 'changed_offline_at', now(), 'synced_at', now()));
create function pg_temp.plan_of(p_customer uuid, p_more jsonb) returns uuid language sql as $$
  select pg_temp.put('recurring_plans', jsonb_build_object('customer_id', p_customer, 'workspace_id', 'd1a00000-0000-4000-8000-000000000001', 'plan_type', 'reminder', 'repeat_every', 1, 'repeat_unit', 'week',
    'first_on', current_date, 'began_on', current_date, 'ends_on', current_date + 60, 'needs_text', 'Zyxmark', 'approval_note', 'Zyxmark', 'signed_by_staff_id', 'd1c00000-0000-4000-8000-000000000003') || p_more) $$;
select pg_temp.plan_of(:cust, '{"status": "awaiting_confirmation"}') as plan \gset
select pg_temp.plan_of(:cust, jsonb_build_object('status', 'cancelled', 'ended_at', now(), 'end_reason', 'Zyxmark'));
select pg_temp.plan_of(:cust, jsonb_build_object('status', 'declined', 'ended_at', now(), 'declined_reason', 'other', 'declined_reason_text', 'Zyxmark'));
select pg_temp.put('recurring_plan_calls', jsonb_build_object('plan_id', :'plan', 'call_purpose', 'confirm', 'outcome', 'declined', 'declined_reason', 'other', 'reason_text', 'Zyxmark', 'created_by', :a_reception));
select pg_temp.put('recurring_plan_changes', jsonb_build_object('plan_id', :'plan', 'change_kind', 'pause', 'reason', 'Zyxmark'));
select pg_temp.put('recurring_plan_dates', jsonb_build_object('plan_id', :'plan', 'original_on', current_date + 7, 'state', 'skipped', 'reason', 'Zyxmark'));
select pg_temp.put('next_step_answers', jsonb_build_object('customer_id', :cust, 'rule_id', gen_random_uuid(), 'answer', 'customer_declined', 'workspace_id', 'd1a00000-0000-4000-8000-000000000001', 'declined_reason', 'other', 'declined_reason_text', 'Zyxmark', 'created_by', :a_reception));
select pg_temp.put('free_delivery_entitlements', jsonb_build_object('customer_id', :cust, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'), 'reason', 'Zyxmark', 'removed_at', now(), 'removed_by', :a_owner, 'removed_reason', 'Zyxmark'));
select pg_temp.put('compensations', jsonb_build_object('customer_id', :cust, 'job_id', :'done', 'kind', 'points', 'points', 5, 'late_minutes', 30, 'status', 'declined', 'decided_at', now(), 'decline_reason', 'Zyxmark'));
select pg_temp.put('referrals', jsonb_build_object('new_customer_id', :cust, 'referrer_customer_id', :other, 'first_job_id', :'done', 'status', 'cancelled', 'cancelled_at', now(), 'cancel_reason', 'Zyxmark'));
select pg_temp.put('payments', jsonb_build_object('job_id', :'done', 'bill_id', :'done', 'kind', 'final', 'payment_mode_id', (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'upi'), 'is_cash_like', false,
  'amount', 100, 'reason', 'Zyxmark paid', 'collected_by_staff_id', :a_reception, 'is_desk_collection', true, 'business_date', current_date, 'created_by', :a_reception)) as payment \gset
set local session_replication_role = origin;

create function pg_temp.try_late(p_job uuid) returns text language sql as $$
  insert into public.offline_changes (tenant_id, branch_id, job_id, client_change_id, change_kind, payload, changed_offline_at, outcome, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_job, gen_random_uuid(), 'note', '{"body": "Zyxmark"}', now(), 'applied', 'd1c00000-0000-4000-8000-000000000007') returning payload::text $$;

-- Where a word that begins with Zyxmark, or one of the numbers, still stands.
create function pg_temp.still_there() returns text language plpgsql as $$
declare w record; v_found boolean; v_list text[] := '{}';
begin
  for w in select n.nspname, c.relname, a.attname from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
           where c.relkind = 'r' and n.nspname in ('public', 'app', 'app_auth', 'booking_private', 'field_private', 'locate_private') and a.attnum > 0 and not a.attisdropped
             and format_type(a.atttypid, -1) in ('text', 'jsonb', 'json', 'text[]', 'numeric') loop
    execute format('select exists (select 1 from %I.%I where %I::text ~* ''zyxmark|981234567[012]'')', w.nspname, w.relname, w.attname) into v_found;
    if v_found then v_list := v_list || (case when w.nspname = 'public' then '' else w.nspname || '.' end || w.relname || '.' || w.attname); end if;
  end loop;
  return (select string_agg(x, ' ' order by x) from unnest(v_list) x);
end;
$$;
select is((select string_agg(g.col, ' ' order by g.col) from gone g where g.col <> all (regexp_split_to_array(pg_temp.still_there(), ' '))),
  'booking_requests.pin_code customer_addresses.pin_code customer_addresses.state_code leads.pin_code', 'before: the person stands in every place of the list, four of them only with a code of the area');

-- ======================================================================== removed
create function pg_temp.remove(p_user uuid, p_customer uuid) returns text language plpgsql as $$
declare v_state text; v_text text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  perform public.anonymise_customer(p_customer, 'Asked for it', 'REMOVE');
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate, v_text = message_text;
  perform set_config('role', 'none', true);
  return v_state || ' ' || v_text;
end;
$$;
select is(left(pg_temp.remove(:a_reception, :cust), 5), '42501', 'the front desk may not do it');
-- Also when the company has switched these parts off.
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason, created_by)
select :tenant_a, k, 'off', 'Test', :super_admin from unnest(array['leads', 'loyalty', 'recurring_orders']) k
on conflict (tenant_id, module_key) do update set override_state = 'off';
select matches(pg_temp.remove(:a_owner, :cust), 'open work: PD-996003\. Finish', 'refused while an order is open (DL-6048); a lead cannot hold it up while leads are switched off');
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'other', cancel_reason_text = 'Zyxmark called' where id = :'still_open';
select is(pg_temp.remove(:a_owner, :cust), 'ok', 'the Super Admin removes the personal details, also of parts that are switched off');
select is(pg_temp.still_there(), 'jobs.needs_text leads.mobile payments.reason', 'after: nowhere, except in the payment, and in the order and the lead of somebody else');
select is((select string_agg(job_number, ' ' order by job_number) from public.jobs where needs_text ~ 'Zyxmark'), 'PD-996004', 'the order of somebody else keeps its words');

select is((select concat_ws(' ', (select count(pin_code) + count(ip_address) from public.booking_requests where id = :'booking'), (select count(pin_code) from public.leads where id = :'lead'),
  (select count(pin_code) + count(state_code) from public.customer_addresses where customer_id = :cust))), '0 0 0', 'the code of the area is gone too');

-- The records themselves stay.
select is((select concat_ws(' ', status, converted_job_id = :'done', coalesce(mobile, '-'), closed_reason, erased_at is not null) from public.leads where id = :'lead'), 'converted t - Removed t', 'the lead still leads to its order');
select is((select concat_ws(' ', status, coalesce(mobile, '-'), closed_reason) from public.leads where id = :'lead_open'), 'closed_not_interested - Customer removed', 'an open lead with their number ends: there is nobody to call');
select is((select concat_ws(' ', name, mobile, status) from public.leads where id = :'lead_other'), 'Shares the phone +919812345670 new', 'a lead of another customer with the same number is not touched');
select is((select concat_ws(' ', name, mobile) from public.customers where id = :other), 'Somebody else +919812345679', 'nor is the other customer');
select is((select concat_ws(' ', product_stars, driver_stars, comment is null) from public.ratings where id = :'rating'), '2 3 t', 'the stars stay');
select is((select concat_ws(' ', complaint_number, status, description, resolution_note) from public.complaints where id = :'complaint'), 'CP-990001 resolved Removed Removed', 'the complaint stays');
select is((select concat_ws(' ', event_key, credits, coalesce(to_mobile, '-'), body_shown) from public.sms_log where id = :'sms'), 'rating_link 1 - Removed', 'what a message cost stays');
select is((select params from public.notifications where id = :'told'), '{"customer": "Removed", "ends_on": "2027-01-01"}'::jsonb, 'a notification does not name them');
select is((select concat_ws(' ', status, needs_text, end_reason) from public.recurring_plans where id = :'plan'), 'cancelled Removed Customer removed', 'the recurring order has ended');
select is((select concat_ws(' ', amount, reason) from public.payments where id = :'payment'), '100.00 Zyxmark paid', 'a payment is never changed');
select is((select count(*) from booking_private.sessions where mobile = '+919812345670'), 0::bigint, 'and their booking page is closed');

-- ======================================================================== nothing else can change these records
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
declare v_state text;
begin
  execute p_sql;
  raise exception 'it was accepted' using errcode = 'P9999';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate;
  return v_state;
end;
$$;
select is(pg_temp.try(format('update public.ratings set comment = null where id = %L', :'rating')), '42501', 'a rating cannot be changed outside a removal');
select is(pg_temp.try(format('update public.lead_calls set note = null where id = %L', :'call')), '42501', 'nor a call');
select is(pg_temp.try(format('update public.follow_up_items set note = null where id = %L', :'item')), '42501', 'nor a finished task');
select is(pg_temp.try(format('update public.sms_log set to_mobile = %L where id = %L', '+919812345675', :'sms')), '42501', 'nor a message that was sent');
select is(pg_temp.try(format('update public.booking_requests set mobile = %L where id = %L', '+919812345675', :'booking')), '42501', 'nor a booking');
select set_config('app.erasing', 'on', true);
select is(pg_temp.try(format('update public.ratings set comment = %L where id = %L', 'Very good', :'rating')), '42501', 'and a removal can only take words away');
select is(pg_temp.try(format('update public.ratings set product_stars = 5 where id = %L', :'rating')), '42501', 'not change stars');
select is(pg_temp.try(format('delete from public.ratings where id = %L', :'rating')), '42501', 'not delete');
select is(pg_temp.try(format('update public.payments set reason = null where id = %L', :'payment')), '42501', 'and never touches money');
select is(pg_temp.try(format('update public.sms_log set provider = %L, body_shown = %L where id = %L', 'other', 'Hello', :'sms')), '42501', 'nor what became of a message');
select set_config('app.erasing', '', true), set_config('request.jwt.claims', '', true);
select is(pg_temp.try('update public.leads set mobile = null where mobile is not null'), '23514', 'a lead without a number is one of a removed person');
select is(pg_temp.try('update public.sms_log set to_mobile = null where to_mobile is not null'), '42501', 'the same for a message');
select is(pg_temp.try('insert into public.sms_otps (tenant_id, purpose, code_hash, expires_at, request_key) values (''d1000000-0000-4000-8000-000000000000'', ''booking'', repeat(''b'', 64), now() + interval ''5 minutes'', gen_random_uuid())'), '23514', 'and for a code');
select ok(not has_function_privilege('authenticated', 'app.erase_customer_words(uuid, uuid[], text[])', 'execute')
      and not has_function_privilege('service_role', 'app.erase_customer_words(uuid, uuid[], text[])', 'execute')
      and not has_function_privilege('anon', 'app.is_erasing()', 'execute'), 'nobody can call the removal of words by itself');
-- ======================================================================== an order that came in without a number
select is(pg_temp.try_late(:'done'), '{}', 'what a phone sends late for an order of a removed customer is kept without its words');
insert into public.customers (id, tenant_id, mobile, alternate_phone, name, source) values
  ('d7e00000-0000-4000-8000-000000000011', :tenant_a, '+919812345681', '+919812345682', 'Quorba Person', 'import'),
  ('d7e00000-0000-4000-8000-000000000012', :tenant_a, null, null, 'Quorba at the door', 'import');
update public.customers set is_name_pending = false where id = 'd7e00000-0000-4000-8000-000000000012';
select pg_temp.order_for('PD-996005', 'd7e00000-0000-4000-8000-000000000012') as walk_in \gset
update public.jobs set is_number_pending = true where id = :'walk_in';
set local session_replication_role = replica;
select pg_temp.put('attachments', jsonb_build_object('customer_id', 'd7e00000-0000-4000-8000-000000000012', 'job_id', :'walk_in', 'purpose', 'job_photo', 'storage_path', 'd1000000-0000-4000-8000-000000000000/customers/d7e00000-0000-4000-8000-000000000012/d7e00000-0000-4000-8000-000000000019.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 9, 'file_name', 'Quorba.jpg')) as walk_in_file \gset
select pg_temp.put('rating_links', jsonb_build_object('job_id', :'walk_in', 'token_hash', '\x' || repeat('02', 32), 'expires_at', now() + interval '3 days')) as walk_in_link \gset
select pg_temp.put('sms_log', jsonb_build_object('template_id', gen_random_uuid(), 'event_key', 'rating_link', 'to_mobile', '+919812345682', 'body_shown', 'Hello Quorba', 'segments', 1, 'credits', 1)) as second_sms \gset
set local session_replication_role = origin;
-- A record that holds more than the order stays as it is: with a note, with another order, with a record merged into it.
create function pg_temp.keeps(p_sql text) returns text language plpgsql as $$
declare v text;
begin
  execute p_sql;
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform public.set_job_mobile((select id from public.jobs where job_number = 'PD-996005'), '9812345681');
  select c.status into v from public.customers c where c.id = 'd7e00000-0000-4000-8000-000000000012';
  raise exception 'back' using errcode = 'P0999';
exception when sqlstate 'P0999' then
  return v;
end;
$$;
select is(pg_temp.keeps($$select pg_temp.put('customer_notes', '{"customer_id": "d7e00000-0000-4000-8000-000000000012", "body": "Quorba rings twice"}')$$), 'active', 'a record with a note is left for a person to merge');
select is(pg_temp.keeps($$select pg_temp.order_for('PD-996006', 'd7e00000-0000-4000-8000-000000000012')$$), 'active', 'so is one with another order');
select pg_temp.login_as(:a_owner);
select is(public.set_job_mobile(:'walk_in', '9812345681'), 'd7e00000-0000-4000-8000-000000000011', 'the number turns out to be a customer''s');
select set_config('request.jwt.claims', '', true);
select is((select concat_ws(' ', status, merged_into_customer_id) from public.customers where id = 'd7e00000-0000-4000-8000-000000000012'), 'merged d7e00000-0000-4000-8000-000000000011', 'the record that was left behind is theirs now');
select is((select count(*) from public.activity_log where action = 'customers.customer.merged' and record_id = 'd7e00000-0000-4000-8000-000000000012'), 1::bigint, 'and the activity log says so');
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'other', cancel_reason_text = 'Quorba called' where id = :'walk_in';
select is(pg_temp.remove(:a_owner, 'd7e00000-0000-4000-8000-000000000011'), 'ok', 'then that customer is removed');
select is((select string_agg(coalesce(name, '-') || coalesce(mobile, '-'), ' ' order by id) from public.customers where id in ('d7e00000-0000-4000-8000-000000000011', 'd7e00000-0000-4000-8000-000000000012') and name ~ 'Quorba'), null, 'no name is left on either record');
select is((select concat_ws(' ', (select erased_at is not null from public.attachments where id = :'walk_in_file'), (select revoked_at is not null from public.rating_links where id = :'walk_in_link'),
  (select coalesce(to_mobile, '-') || body_shown from public.sms_log where id = :'second_sms'))), 't t -Removed', 'their file goes, the unused rating link is closed, and so does a message to their second number');

select is(pg_temp.remove(:a_owner, :cust), '42501 Only an active customer can be removed. Remove the record it was merged into.', 'and a removed person is not removed twice');

select * from finish();
rollback;
