-- The built-in roles as they are delivered (M13). Each action of every door is asked by a person of each
-- role: what their role gives them works, everything else is refused. Then the same people work at another
-- location and ask for the records of this one.
begin;
\ir _fixtures.psql
\ir _doors.psql
\ir _needs.psql

select plan(12);

create temp table sides as
select t.tenant, o.tenant as other, w.val::uuid as owner from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant join world w on w.tenant = t.tenant and w.name = 'owner'
where t.name = 'tenant' and t.tenant = :tenant_a;
do $$ declare r record; begin for r in select s.tenant, d.args from sides s, doors d loop perform pg_temp.fill(r.tenant, r.args); end loop; end; $$;
select pg_temp.take_ids();
create temp table asks as
select door || ' ' || action as what, case when door = 'direct' then 'authenticated' else 'service_role' end as as_role, pg_temp.door_sql(door, action, args, :tenant_a) as q from doors;

-- Four new people, one of each office role: nothing here is their own. The field person did these orders.
\set one   '''d1b00000-0000-4000-8000-000000000001'''
\set three '''d1b00000-0000-4000-8000-0000000000f9'''
create temp table people as
select ('d1f00000-0000-4000-8000-00000000000' || row_number() over (order by r.base_key))::uuid as id, r.id as role_id, r.base_key as role
from public.roles r where r.tenant_id = :tenant_a and r.is_built_in and r.base_key not in ('owner', 'field_staff');
insert into auth.users (id, email) select id, role || '@third.test.invalid' from people;
insert into public.staff_profiles (id, tenant_id, user_id, full_name, username, mobile, email, role_id, status, joined_on)
select id, :tenant_a, id, 'Third ' || role, 'third.' || left(role, 6), '+91981111000' || right(id::text, 1), role || '@third.test.invalid', role_id, 'active', current_date from people;
insert into public.staff_branches (tenant_id, staff_id, branch_id) select :tenant_a, id, :one from people;
insert into people select :a_field1, role_id, 'field_staff' from public.staff_profiles where id = :a_field1;
insert into people select :a_owner, role_id, 'owner' from public.staff_profiles where id = :a_owner;
select is((select string_agg(role, ' ' order by role) from people), 'branch_manager cashier field_staff owner receptionist verifier', 'every built-in role has a person');

-- ================================================================================ 1. at the location
create temp table did as select p.role, a.what, pg_temp.try_it(p.id, a.as_role, a.q) as a from people p, asks a;
create temp table may as
select p.role, n.door || ' ' || n.action as what, case n.how when 'all' then bool_and(g.permission_key is not null) else bool_or(g.permission_key is not null) end as yes,
       coalesce(bool_or(g.scope <> 'full'), false) as is_part
from people p cross join needs n cross join lateral unnest(string_to_array(n.keys, ',')) k
left join public.role_permissions g on g.role_id = p.role_id and g.permission_key = k and g.is_granted
group by p.role, n.door, n.action, n.how;
select cmp_ok((select count(*)::int from may where not yes), '>', 400, 'many rights are missing in these roles');
-- Their own drivers' pay plan is a manager's by section 8.1; an own photo and own papers are everybody's.
select is((select string_agg(role || ': ' || what, ', ' order by role, what) from may join did using (role, what) where not yes and a like 'did %'),
          'branch_manager: driver_pay_action assign_driver, field_staff: field_extras_action staff_photo_set, field_staff: staff_documents_action add',
          'without the right nothing is done, but for a manager''s own drivers and a person''s own photo and papers');
select is((select string_agg(role || ': ' || what || ' ' || a, e'\n') from may join did using (role, what) where not yes and a not like 'did %' and a !~ '^refused (42501|P0002) '
             and not (what = 'direct reorder_workspace_stages' and a like 'refused 22023 %')), null, 'and the refusal is a plain "not allowed" or "not found"');
-- A dispute is about an own line, a call list item is not an order yet, a lead for somebody else is a manager's,
-- and so is cash of somebody who left (DL-6049): the right to receive cash is not enough for it, nor is the role of
-- Branch Manager, when the person is not named as the manager of that location (as for the driver's limit).
select is((select string_agg(role || ': ' || what, ', ' order by role, what) from may join did using (role, what) where yes and not is_part and a not like 'did %'
             and what not in ('earnings_action dispute_line', 'leads_action convert_item')), 'branch_manager: money_action receive_left_staff, cashier: money_action receive_left_staff, receptionist: leads_action add_lead, receptionist: money_action receive_left_staff', 'with the right it works');
-- A verifier moves only what waits for a check. A field person leaves bills, refunds and Pay Later to the office.
select is((select string_agg(role || ': ' || what || ' ' || split_part(split_part(a, '|', 1), ' ', 3), ', ' order by role, what) from may join did using (role, what) where yes and is_part and a not like 'did %'),
          'field_staff: memberships_action share_wallet not_allowed, field_staff: money_action add_bill_photo office_bills, field_staff: money_action add_invoice_row office_bills, '
          || 'field_staff: money_action bill_photo_looked_at not_allowed, field_staff: money_action check_bill_photo office_bills, field_staff: money_action mark_no_invoice office_bills, '
          || 'field_staff: money_action remove_bill_photo office_bills, field_staff: money_action set_delivery_fee office_bills, field_staff: money_action set_invoice_number office_bills, '
          || 'field_staff: pay_later_action open_reminder not_allowed, field_staff: pay_later_action record_settlement not_allowed, field_staff: points_action advance_to_points office_refunds, field_staff: points_action note_reminder not_allowed, '
          || 'verifier: jobs_action confirm_pending_lead not_allowed, verifier: jobs_action move_job_stage not_allowed, verifier: jobs_action set_lead_location not_allowed',
          'a right in part works in part');

-- Actions with no right of their own: what a person of the role does with an order they may see, with
-- their own account, or as the location's manager.
create temp table own_things as select what from did where role = 'verifier' and a like 'did %' and what not in (select what from may)
  and what not in ('messaging_action open_google_review', 'messaging_action open_template', 'messaging_action send_rating_link', 'next_step_action answer', 'order_action add_note', 'sms_options_action rating_sms');
select is((select string_agg(what, ', ' order by what) from own_things),
          'admin_action save_my_details, admin_action save_my_new_order_alert, announcements_action acknowledge, announcements_action read, direct my_session_end, direct push_register, direct set_my_ai_access, '
          || 'direct set_my_landing_page, direct set_my_rail_tone, field_action consent, field_action location, field_extras_action log_outside_area, sign_in_action end_my_others, sign_in_action fresh_step, sign_in_action fresh_step_give, '
          || 'sign_in_action my_authenticator, sign_in_action my_two_factor, sign_in_action my_username', 'everybody may do these for themselves');
select is((select string_agg(role || ' > ' || ws, e'\n' order by role) from (
            select role, string_agg(what, ', ' order by what) as ws from did where a like 'did %' and role <> 'owner' and what not in (select what from may) and what not in (select what from own_things) group by role) x),
'branch_manager > earnings_action correct_team, field_action tracking_link, field_extras_action checklist_photo_add, jobs_action add_job_attachment, jobs_action set_job_custom_value, jobs_action set_job_mobile, jobs_action update_job_request, leads_action record_call, leads_action update_lead, locate_action new_link, locate_action set_point, messaging_action open_google_review, messaging_action open_template, messaging_action send_rating_link, next_step_action answer, order_action add_note, order_uploads_action add, referrals_action record, sms_options_action rating_sms, sms_options_action tracking_sms
cashier > field_extras_action checklist_photo_add, jobs_action add_job_attachment, jobs_action set_job_custom_value, jobs_action set_job_mobile, jobs_action update_job_request, locate_action new_link, locate_action set_point, messaging_action open_google_review, messaging_action open_template, messaging_action send_rating_link, next_step_action answer, order_action add_note, order_uploads_action add, referrals_action record, sms_options_action rating_sms
field_staff > field_action complete, field_action start, field_action tracking_link, field_extras_action checklist_photo_add, jobs_action add_job_attachment, jobs_action set_job_custom_value, jobs_action set_job_mobile, jobs_action update_job_request, locate_action new_link, locate_action set_point, messaging_action open_google_review, messaging_action open_template, messaging_action send_rating_link, money_action cancel_handover, next_step_action answer, order_action add_note, order_uploads_action add, referrals_action record, sign_in_action end_session, sms_options_action rating_sms, sms_options_action tracking_sms
receptionist > field_action tracking_link, field_extras_action checklist_photo_add, jobs_action add_job_attachment, jobs_action set_job_custom_value, jobs_action set_job_mobile, jobs_action update_job_request, locate_action new_link, locate_action set_point, messaging_action open_google_review, messaging_action open_template, messaging_action send_rating_link, next_step_action answer, order_action add_note, order_uploads_action add, referrals_action record, sms_options_action rating_sms, sms_options_action tracking_sms
verifier > messaging_action open_google_review, messaging_action open_template, messaging_action send_rating_link, next_step_action answer, order_action add_note, sms_options_action rating_sms', 'and these with an order they may see');

-- ================================================================================ 2. from another location
insert into public.branches (id, tenant_id, name, trade_name, type_label, phone, pin_code, address_line1, city, state_code, country_code, address)
select :three, tenant_id, 'Third place', 'Third', type_label, phone, pin_code, address_line1, city, state_code, country_code, address from public.branches where id = :one;
delete from people where role in ('owner', 'field_staff');
insert into public.staff_branches (tenant_id, staff_id, branch_id) select :tenant_a, id, :three from people;
update public.staff_branches set is_active = false where staff_id in (select id from people) and branch_id = :one;
update public.staff_profiles set incentive_approver_staff_id = null where tenant_id = :tenant_a;
create temp table far as select p.role, a.what, pg_temp.try_it(p.id, a.as_role, a.q) as a from people p, asks a;
-- A customer belongs to the whole company: details, Pay Later limit, prepaid balance and offers go with them.
select is((select string_agg(role || ' > ' || ws, e'\n' order by role) from (
            select role, string_agg(what, ', ' order by what) as ws from far where a like 'did %' and what not in (select what from own_things) group by role) x),
'branch_manager > direct change_customer_mobile, direct create_customer, direct merge_customers, memberships_action share_wallet, offers_action add_free_delivery, offers_action remove_free_delivery, pay_later_action open_reminder, pay_later_action set_limit, points_action note_reminder, reports_action save_own, sms_options_action change_mobile, vouchers_action set_vip
cashier > direct create_customer, memberships_action share_wallet, pay_later_action open_reminder, points_action note_reminder, reports_action save_own
receptionist > direct create_customer, memberships_action share_wallet, pay_later_action open_reminder, points_action note_reminder
verifier > memberships_action share_wallet, pay_later_action open_reminder, points_action note_reminder', 'from another location only what belongs to a customer of the whole company is changed');

\ir _reads.psql
create temp table heard as select p.role, c.f, c.q, pg_temp.answer(p.id, c.q) as a from people p, calls c;
create temp table here as
select id::text as id from public.jobs where branch_id = :one union select job_number from public.jobs where branch_id = :one union select id::text from public.payments where branch_id = :one
union select id::text from public.complaints where branch_id = :one union select id::text from public.leads where branch_id = :one union select id::text from public.trips where branch_id = :one
union select id::text from public.incentive_lines where branch_id = :one union select id::text from public.recurring_plans where branch_id = :one;
-- The first orders of the example company have the numbers of its roles.
delete from here where id in (select id::text from public.roles);
select is((select string_agg(distinct f, ' ' order by f) from heard h cross join lateral pg_temp.words(h.a) u join here l on l.id = u where position(u in h.q) = 0),
          'pay_later_customer points_customer', 'and no order, payment, lead, complaint, trip or incentive of this one is read, but on the customer''s own account');
create temp table rows_far as
select p.role, c.relname::text as t, pg_temp.answer(p.id, format('select count(*)::text from public.%I where branch_id = %L', c.relname, :one)) as a
from people p, pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and has_table_privilege('authenticated', c.oid, 'select')
  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and not a.attisdropped);
select is((select string_agg(distinct t, ' ' order by t) from rows_far where a <> '0'),
          'appointment_settings branch_pincodes customer_memberships membership_entries point_entries quick_entry_button_branches referrals staff_branches voucher_uses wallet_entries',
          'nor a row of it, but the settings of the place, that they once worked there and the customer''s own account');
select is((select string_agg(role || ' ' || what || ': ' || a, e'\n') from (select * from did union all select * from far) x where a like 'refused%' and a !~ '^refused (42501|P0002|22023|23514|55000) '), null, 'every refusal is a rule, never a fault');

select * from finish();
rollback;
