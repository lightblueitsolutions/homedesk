-- Every permission by direct request (M13). The doors are asked without the screens, with records that
-- exist, by people whose role has every right, no right, and every right but one. The rights and the
-- actions come from the database: a new one that is not in these lists makes this test fail.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(17);

create temp table sides as
select case t.val when :tenant_a then 'first' else 'second' end as who, t.tenant, o.tenant as other, w.val::uuid as owner
from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant join world w on w.tenant = t.tenant and w.name = 'owner'
where t.name = 'tenant';
do $$ declare r record; begin for r in select s.tenant, d.args from sides s, doors d loop perform pg_temp.fill(r.tenant, r.args); end loop; end; $$;
select pg_temp.take_ids();

-- The person who took and does the orders of this walk is no Super Admin here, and has a role of their
-- own. A second person of the same location has nothing to do with these orders.
\set r_walk '''d1e00000-0000-4000-8000-0000000007b1'''
\set r_none '''d1e00000-0000-4000-8000-0000000007b2'''
insert into public.roles (id, tenant_id, name) values (:r_walk, :tenant_a, 'Every right'), (:r_none, :tenant_a, 'No right');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) select :tenant_a, :r_walk, k.key, 'full' from public.permission_keys k;
set local session_replication_role = replica;
update public.staff_profiles set role_id = :r_walk where id = :a_owner;
update public.staff_profiles set role_id = :r_none where id = :a_verifier;
set local session_replication_role = origin;

-- The role of this walk without these rights; every other one stays.
create function pg_temp.without(p_keys text[]) returns void language sql as $$
  update public.role_permissions set is_granted = permission_key <> all (p_keys)
  where role_id = 'd1e00000-0000-4000-8000-0000000007b1' and is_granted <> (permission_key <> all (p_keys));
$$;
create temp table asks as
select door, action, case when door = 'direct' then 'authenticated' else 'service_role' end as as_role, pg_temp.door_sql(door, action, args, :tenant_a) as q from doors;
create temp table tried as
select 'every right' as who, door, action, pg_temp.try_it(:a_owner, as_role, q) as a from asks;
select pg_temp.without((select array_agg(key) from public.permission_keys));
insert into tried select 'no right', door, action, pg_temp.try_it(:a_owner, as_role, q) from asks;
insert into tried select 'a stranger', door, action, pg_temp.try_it(:a_verifier, as_role, q) from asks;

-- ================================================================================ 1. a role with no right
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from tried where who = 'a stranger' and a like 'did %'),
          'admin_action save_my_details, admin_action save_my_new_order_alert, announcements_action acknowledge, announcements_action read, direct my_session_end, direct push_register, '
          || 'direct set_my_ai_access, direct set_my_landing_page, direct set_my_rail_tone, field_action consent, field_action location, field_extras_action log_outside_area, '
          || 'sign_in_action end_my_others, sign_in_action fresh_step, sign_in_action fresh_step_give, sign_in_action my_authenticator, sign_in_action my_two_factor, sign_in_action my_username',
          'with no right a person changes only their own details, sign-in and screens');
select is((select string_agg(distinct door || ' ' || action || ': ' || a, e'\n') from tried where who <> 'every right' and a like 'refused%' and a !~ '^refused (42501|P0002|22023|23514|55000) '), null,
          'every refusal is a plain "not allowed", "not found" or a rule of the order, never a fault');
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from tried where who = 'no right' and a like 'did %'),
          -- Orders, calls, cash and reports of their own, and their own sign-in.
          'admin_action save_my_details, admin_action save_my_new_order_alert, announcements_action acknowledge, announcements_action read, '
          || 'announcements_action withdraw, direct my_session_end, direct push_register, direct set_my_ai_access, direct set_my_landing_page, '
          || 'direct set_my_rail_tone, field_action complete, field_action consent, field_action location, field_action start, field_action tracking_link, '
          || 'field_extras_action checklist_photo_add, field_extras_action checklist_photo_remove, field_extras_action log_outside_area, '
          || 'field_extras_action staff_photo_remove, jobs_action add_job_attachment, jobs_action set_job_custom_value, jobs_action set_job_mobile, '
          || 'jobs_action update_job_request, leads_action convert_lead, leads_action record_call, leads_action update_lead, locate_action new_link, '
          || 'locate_action revoke, locate_action set_point, messaging_action open_google_review, messaging_action open_template, '
          || 'messaging_action send_rating_link, money_action cancel_handover, money_action confirm_handover, next_step_action answer, offline_action sync, order_action add_note, '
          || 'order_action remove_file, order_uploads_action add, order_uploads_action remove, owner_handover_action cancel, owner_handover_action resend_from, '
          || 'referrals_action record, reports_action remove_own, sign_in_action end_my_others, sign_in_action fresh_step, sign_in_action fresh_step_give, sign_in_action my_authenticator, sign_in_action my_two_factor, '
          || 'sign_in_action my_username, sms_options_action rating_sms, sms_options_action tracking_sms',
          'and with their own orders, calls and cash, what those need');

-- What a person with no right reads: every function, for every record of the company.
\ir _reads.psql
delete from calls where tenant <> :tenant_a;
create temp table stranger as select c.f, c.arg, c.q, pg_temp.answer(:a_verifier, c.q) as a from calls c;
select is((select string_agg(f, ' ' order by f) from (
             select distinct s.f from stranger s cross join lateral pg_temp.words(s.a) u join ids i on i.id = u and i.tenant = :tenant_a
             where position(u in s.q) = 0 and u <> :a_verifier::text) x),
          -- staff_frame and home_page put the same lists together (DL-5752; 99_m3_home_trips.test.sql compares them).
          'announcements_for_me field_offline_pack home_page my_access my_ai_state my_sessions staff_directory staff_document_types staff_frame workspace_board',
          'and reads only their own access, news for them, colleagues'' names, and the lists that the screens need');

-- ================================================================================ 2. what stays with the Super Admin
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from tried where who = 'every right' and a not like 'did %'),
          'access_action reenable, access_action sign_out_everywhere, admin_action change_branch_code_format, admin_action copy_role, admin_action save_branch, '
          || 'admin_action save_branch_words, admin_action save_company_settings, admin_action save_role, auto_close_action save, branch_hours_action add_company_holidays, '
          || 'branch_hours_action add_holiday, branch_hours_action remove_company_holiday, branch_hours_action remove_holiday, branch_hours_action save_week, briefing_action save, company_download_action ask, company_download_action open, company_download_action send_code, complaints_action save_settings, '
          || 'dashboard_action create_viewer_role, dashboard_action set_role_key, direct save_terminology, direct set_company_display, direct set_role_ai_assistant, '
          || 'direct set_workspace_delivered_column, earnings_action continue_plan, earnings_action correct_team, field_action history_setting, '
          || 'field_extras_action save_pincodes, incentive_calculator_action save_settings, jobs_action save_cancel_category, jobs_action save_job_settings, '
          || 'leads_action save_win_back, locate_action attach, locate_action save_settings, memberships_action cancel_sale, memberships_action extend, messaging_action save_channels, messaging_action save_rating_settings, '
          || 'messaging_action set_review_link, money_action override_driver_limit, money_action receive_left_staff, money_action set_day_close_alert, month_statement_action save_left, '
          || 'next_step_action save_rule, offline_action review_conflict, offline_action save_settings, order_action remove_note, owner_handover_action confirm_from, '
          || 'owner_handover_action confirm_to, owner_handover_action send_to, owner_handover_action start, pay_later_action save_settings, '
          || 'pay_later_action write_off, recurring_action set_max_months, retention_action preview, retention_action save_settings, scorecard_action save_settings, sign_in_action end_session, '
          || 'sign_in_action mobile_sign_in, sign_in_action my_backup_codes, sign_in_action role_two_factor, '
          || 'sign_in_action save_rules, sms_options_action cancel_send_code, sms_options_action cancel_with_code, sms_options_action mobile_send_code, '
          || 'sms_options_action save_settings, staff_documents_action remove, vouchers_action apply',
          'with every right that can be given, these stay with the Super Admin, the location''s own manager, or wait for a rule of the order');

-- ================================================================================ 3. every action and its right
-- all: each of these rights alone is missing and the action is refused. any: one of them is enough.
\ir _needs.psql
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from (
             (select e.door, e.action from tried e join tried n using (door, action) where e.who = 'every right' and n.who = 'no right' and e.a like 'did %' and n.a not like 'did %'
              except select door, action from needs)) x), null, 'every action that needs a right is in the list');
create temp table missing as
select n.door, n.action, n.how, k.keys, null::text as a from needs n, lateral (
  select array[u] as keys from unnest(string_to_array(n.keys, ',')) u where n.how = 'all' union all select string_to_array(n.keys, ',') where n.how = 'any') k;
do $$
declare r record;
begin
  for r in select distinct keys from missing order by keys loop
    perform pg_temp.without(r.keys);
    update missing m set a = pg_temp.try_it('d1c00000-0000-4000-8000-000000000001', q.as_role, q.q) from asks q where m.keys = r.keys and q.door = m.door and q.action = m.action;
  end loop;
end;
$$;
select cmp_ok((select count(*)::int from missing where a is not null), '>', 150, 'each is asked with that right missing');
select is((select string_agg(door || ' ' || action || ' without ' || array_to_string(keys, ' and ') || ': ' || a, e'\n' order by door, action) from missing
           -- Without the right the stages are not even found, and a lead needs an owner who works leads.
           where a !~ '^refused (42501|P0002) ' and not (action = 'reorder_workspace_stages' and a like 'refused 22023 %') and not (action = 'add_lead' and a like 'refused 23514 owner_invalid%')), null,
          'every right but that one: refused');
create temp table enough as
select n.door, n.action, u as key, array_remove(string_to_array(n.keys, ','), u) as keys, null::text as a from needs n, unnest(string_to_array(n.keys, ',')) u where n.how = 'any';
do $$
declare r record;
begin
  for r in select distinct keys from enough order by keys loop
    perform pg_temp.without(r.keys);
    update enough m set a = pg_temp.try_it('d1c00000-0000-4000-8000-000000000001', q.as_role, q.q) from asks q where m.keys = r.keys and q.door = m.door and q.action = m.action;
  end loop;
end;
$$;
select is((select string_agg(door || ' ' || action || ' with ' || key || ': ' || a, e'\n') from enough where a not like 'did %'), null, 'where one of several rights is enough, each of them is');

-- Nobody changes a person who may do more than they may themselves.
select pg_temp.without(array['jobs.cancel']);
select is((select string_agg(door || ' ' || action, ', ' order by door, action) from asks where action in ('unblock', 'disable', 'suspend', 'unsuspend', 'force_password', 'cancel_force_password', 'link', 'save_staff', 'save_module_exclusions', 'staff_two_factor', 'reset_two_factor')
             and pg_temp.try_it(:a_owner, as_role, q) not like 'refused 42501 %'), null, 'a person with a right that you do not have cannot be changed by you');

-- ================================================================================ 4. one right alone
create function pg_temp.only(p_keys text[]) returns void language sql as $$
  update public.role_permissions set is_granted = permission_key = any (p_keys)
  where role_id = 'd1e00000-0000-4000-8000-0000000007b1' and is_granted <> (permission_key = any (p_keys));
$$;
-- Saving a row of each list as it stands: which rights, alone, are enough to write it?
create temp table saves (t text, col text, id text, v jsonb);
do $$
declare r record; v jsonb; v_col text;
begin
  for r in select t from unnest(app.request_key_write_tables()) t loop
    execute format('select to_jsonb(x) from public.%I x where tenant_id = %L order by id::text = %L desc, id::text !~ ''-0000-4000-8000-0'', id limit 1', r.t, 'd1000000-0000-4000-8000-000000000000', (select val from world where tenant = 'd1000000-0000-4000-8000-000000000000' and name = 'customer')) into v;
    select k into v_col from jsonb_object_keys(v) k
    where k not in ('id', 'tenant_id', 'created_at', 'created_by', 'updated_at', 'updated_by', 'sort_order', 'branch_id')
    order by k in ('is_active', 'display_name', 'name', 'label', 'body') desc, k limit 1;
    insert into saves values (r.t, v_col, v ->> 'id', v -> v_col);
  end loop;
end;
$$;
select is((select count(*)::int from saves where id is not null), cardinality(app.request_key_write_tables()), 'every list has a row to try');
create temp table alone (key text, t text);
do $$
declare k text;
begin
  for k in select '-' union all select key from public.permission_keys loop
    perform pg_temp.only(array[k]);
    insert into alone select k, s.t from saves s
    where pg_temp.try_it('d1c00000-0000-4000-8000-000000000001', 'authenticated', format('select public.keyed_write(%L, ''update'', %L, %L, gen_random_uuid()::text)::text', s.t, s.id, jsonb_build_object(s.col, s.v))) ~ (':' || s.t || ':update');
  end loop;
end;
$$;
-- The person of this walk did orders: the right to edit customers reaches those of their own orders.
select is((select string_agg(key || ' > ' || ts, e'\n' order by key) from (select key, string_agg(t, ' ' order by t) as ts from alone group by key) x),
'access.manage_settings > flag_types message_templates payment_modes quick_entry_button_branches quick_entry_buttons transport_options workspace_custom_fields workspace_stages workspace_upload_rules workspaces
customers.edit > customers
customers.view > attachments customer_flags customer_notes
field.manage_vehicles > external_driver_branches external_drivers vehicle_branches vehicles
settings.custom_fields.manage > workspace_custom_fields
settings.customer_flags.manage > flag_types
settings.external_drivers.manage > external_driver_branches external_drivers
settings.order_uploads.manage > workspace_upload_rules
settings.payment_modes.manage > payment_modes
settings.quick_entry.manage > quick_entry_button_branches quick_entry_buttons
settings.stages.manage > workspace_stages
settings.templates.manage > message_templates
settings.transport.manage > transport_options
settings.vehicles.manage > vehicle_branches vehicles
settings.workspaces.manage > workspaces', 'each right writes its own lists and no other');

-- What a right lets a person read: the answer without it and with it, the other rights in "beside" given.
-- Read by the second person, who has no order of their own to see.
set local session_replication_role = replica;
update public.staff_profiles set role_id = :r_walk where id = :a_verifier;
set local session_replication_role = origin;
create temp table opens (key text primary key, beside text, q text, a text, b text);
insert into opens (key, beside, q) values
  ('access.all_branches', '', 'select count(*)::text from public.branches'),
  ('access.view_activity_log', '', 'select count(*)::text from public.activity_log'),
  ('ai_assistant.view', '', 'select public.ai_assistant_settings()::text'),
  ('insights.view_dashboard', '', 'select public.dashboard_day()::text'),
  ('messaging.view_ratings', '', 'select count(*)::text from public.ratings'),
  ('reports.campaigns.view', '', 'select public.report_campaigns(null, null, null, null)::text'),
  ('reports.points.view', '', 'select public.report_points(null, null, null, null)::text'),
  ('reports.vouchers.view', '', 'select public.report_vouchers(null, null, null, null)::text'),
  ('reports.campaigns.export', 'reports.campaigns.view', 'select public.report_campaigns(null, null, null, null) ->> ''can_export'''),
  ('reports.points.export', 'reports.points.view', 'select public.report_points(null, null, null, null) ->> ''can_export'''),
  ('reports.vouchers.export', 'reports.vouchers.view', 'select public.report_vouchers(null, null, null, null) ->> ''can_export'''),
  ('insights.compare_branches', 'reports.points.view', 'select public.report_points(null, null, null, null) ->> ''can_compare'''),
  ('settings.booking_rules.view', '', 'select public.booking_settings()::text'),
  ('settings.incentive_rules.view', '', 'select public.earnings_rules()::text'),
  ('settings.vehicles.view', '', 'select count(*)::text from public.vehicles'),
  ('settings.external_drivers.view', '', 'select count(*)::text from public.external_drivers'),
  ('settings.workspaces.view', '', 'select count(*)::text from public.workspace_team_rule_changes'),
  ('jobs.edit_completed', 'jobs.view_queue', pg_temp.fill(:tenant_a, 'select app.jobs_can_edit(j)::text from public.jobs j where j.id = ''@job_done''')),
  ('access.export_activity_log', 'access.view_activity_log', 'select app.has_permission(''access.export_activity_log'')::text');
do $$
declare r record;
begin
  for r in select * from opens loop
    perform pg_temp.only(string_to_array(r.beside, ','));
    update opens set a = pg_temp.answer('d1c00000-0000-4000-8000-000000000005', r.q) where key = r.key;
    perform pg_temp.only(string_to_array(r.beside, ',') || r.key);
    update opens set b = pg_temp.answer('d1c00000-0000-4000-8000-000000000005', r.q) where key = r.key;
  end loop;
end;
$$;
select is((select string_agg(key || ': ' || left(a, 80), e'\n') from opens where a = b or a !~ '^(0|1|false|refused.*|)$'), null, 'nothing to read without the right');
select is((select string_agg(key || ': ' || left(b, 80), e'\n') from opens where a = b or b ~ '^(0|false|refused.*|)$'), null, 'and something with it');

-- A flag is seen with the customer, and taken off only with its own right.
create function pg_temp.flag_off() returns text language sql as $$
  select split_part(pg_temp.try_it('d1c00000-0000-4000-8000-000000000001', 'authenticated', format('select public.keyed_write(''customer_flags'', ''update'', %L, ''{"removed_at":"2026-01-01","remove_reason":"Walk"}'', gen_random_uuid()::text)::text', (select id from saves where t = 'customer_flags'))), '|', 1) $$;
select pg_temp.only(array['customers.view']);
select is(pg_temp.flag_off(), 'refused 42501 -', 'a flag stays on without the right to take it off');
select pg_temp.only(array['customers.view', 'customers.remove_flag']);
select matches(pg_temp.flag_off(), ':customer_flags:update', 'and comes off with it');

-- Rights that only open a screen of the Settings: the lists behind them are read by the order pages too.
-- tests/acceptance/m13-rights.spec.ts opens each screen with the right and without it.
create temp table screens as select unnest(string_to_array('settings.complaint_rules.view settings.custom_fields.view settings.customer_flags.view settings.delay_alerts.view settings.order_uploads.view settings.payment_modes.view settings.photo_checklist.view settings.quick_entry.view settings.staff_document_types.view settings.stages.view settings.templates.view settings.transport.view', ' ')) as key;
select is((select string_agg(k.key, ' ' order by k.key) from public.permission_keys k
           where k.key not in (select u from needs n, unnest(string_to_array(n.keys, ',')) u union select key from alone union select key from opens union select key from screens union values ('customers.remove_flag'))),
          null, 'every right is tried in this file');

select * from finish();
rollback;
