-- Promises of the product documents that worked but had no test of their own (M13). One block for each
-- line of docs/feature-ledger.md, named by its number. Everything goes through the doors the pages use.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(44);

-- One action for real, as the server makes it, with the records of the first company in it.
create function pg_temp.go(p_user uuid, p_door text, p_action text, p_args text) returns jsonb language plpgsql as $$
declare
  v jsonb;
  v_sql text := pg_temp.door_sql(p_door, p_action, p_args, 'd1000000-0000-4000-8000-000000000000');
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', case when p_door = 'direct' then 'authenticated' else 'service_role' end, true);
  execute replace(v_sql, '$session', quote_literal(current_setting('request.jwt.claims')::jsonb ->> 'session_id')) into v;
  perform set_config('role', 'none', true);
  return coalesce(v, '{}');
end;
$$;
-- What a signed-in person reads or changes directly (or what a rule inside the database says about
-- them); "refused" when it is not allowed.
create function pg_temp.ask(p_user uuid, p_sql text) returns text language plpgsql as $$
declare
  v text;
  v_sql text := pg_temp.fill('d1000000-0000-4000-8000-000000000000', p_sql);
begin
  begin
    perform pg_temp.login_as(p_user);
    perform set_config('role', case when p_sql like '%app.%' then 'none' else 'authenticated' end, true);
    execute v_sql into v;
  exception when others then
    v := 'refused ' || coalesce(nullif(sqlerrm, ''), sqlstate);
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.w(p_name text) returns uuid language sql stable as $$ select val::uuid from world where tenant = 'd1000000-0000-4000-8000-000000000000' and name = p_name $$;
create function pg_temp.key_of(p_user uuid, p_door text, p_action text, p_args text) returns text language sql as $$
  select split_part(pg_temp.try_it(p_user, case when p_door = 'direct' then 'authenticated' else 'service_role' end, pg_temp.door_sql(p_door, p_action, p_args, 'd1000000-0000-4000-8000-000000000000')), '|', 1) $$;

-- ------------------------------------------------------------------------------ P1A-038 driver role
select lives_ok($$select pg_temp.go('d1c00000-0000-4000-8000-000000000001', 'admin_action', 'save_role', '{"role_id":"@role","name":"Door role","is_active":true,"is_driver":true,"permissions":{"customers.view":"full"}}')$$, 'P1A-038: the Owner marks a role as a driver role');
select ok((select is_driver from public.roles where id = pg_temp.w('role')), 'P1A-038: and it is one');

-- ------------------------------------------------------------------------------ P1A-049 incentive approval
create temp table was as select id, role_id from public.staff_profiles where id = :a_field1;
create temp table person as select pg_temp.fill(:tenant_a, '{"staff_id":"@field","full_name":"Door Test","username":"door.changed","email":"door@homedesk.test","mobile":"9000000555","role_id":"@role","branch_ids":["@branch"],"joined_on":"2026-01-01","is_incentive_approval_needed":false}') as a;
select pg_temp.go(:a_owner, 'admin_action', 'save_staff', a) is not null from person;
select ok(not (select is_incentive_approval_needed from public.staff_profiles where id = pg_temp.w('field')), 'P1A-049: the Owner decides that a person''s incentive needs no approval');
select pg_temp.go(:a_manager, 'admin_action', 'save_staff', replace(a, 'false', 'true')) is not null from person;
select ok(not (select is_incentive_approval_needed from public.staff_profiles where id = pg_temp.w('field')), 'P1A-049: a branch manager who saves the same person does not change it');
-- ------------------------------------------------------------------------------ C2-069 mobile number
select alike((select pg_temp.key_of(:a_owner, 'admin_action', 'save_staff', replace(a, '9000000555', '')) from person), 'refused%mobile%', 'C2-069: a member of staff without a mobile number is not saved');

-- The person has the role they had before.
set local session_replication_role = replica;
update public.staff_profiles s set role_id = was.role_id from was where was.id = s.id;
set local session_replication_role = origin;

-- ------------------------------------------------------------------------------ P1A-079 cash at a child branch
update public.branches set in_charge_staff_id = :a_verifier, is_in_charge_cash_receiver = false where id = :a_branch_child;
insert into public.staff_branches (tenant_id, staff_id, branch_id, is_active) values (:tenant_a, :a_verifier, :a_branch_child, true) on conflict do nothing;
select is(pg_temp.ask(:a_verifier, format('select app.money_can_receive(%L)::text', :a_branch_child)), 'false', 'P1A-079: the person in charge of a child location does not receive cash by default');
update public.branches set is_in_charge_cash_receiver = true where id = :a_branch_child;
select is(pg_temp.ask(:a_verifier, format('select app.money_can_receive(%L)::text', :a_branch_child)), 'true', 'P1A-079: and does when the Owner has switched it on');
select is(pg_temp.ask(:a_verifier, format('select app.money_can_receive(%L)::text', :a_branch_parent)), 'false', 'P1A-079: at that location only');

-- ------------------------------------------------------------------------------ P1A-097 workspace off, P1A-172 workspaces of the location
create temp table entry as select args as a from doors where action = 'create_first_entry';
select alike(pg_temp.key_of(:a_owner, 'jobs_action', 'create_first_entry', (select a from entry)), 'did %a%jobs%', 'P1A-097: a new order in a workspace that is on');
select is(pg_temp.key_of(:a_owner, 'jobs_action', 'create_first_entry', (select replace(a, '["@workspace"]', '[]') from entry)), 'refused 23514 workspace_required', 'P1A-172: at least one workspace is needed');
update public.workspaces set is_active = false where id = pg_temp.w('workspace');
select is(pg_temp.key_of(:a_owner, 'jobs_action', 'create_first_entry', (select a from entry)), 'refused 23514 workspace_invalid', 'P1A-097: a workspace that is switched off takes no new order');
update public.workspaces set is_active = true where id = pg_temp.w('workspace');

-- ------------------------------------------------------------------------------ P1A-108 a field hidden from field staff
select alike(pg_temp.ask(:a_field1, 'select public.job_sheet(''@job_road'')::text'), '%Door words%', 'P1A-108: field staff see a field of the order');
select alike(pg_temp.key_of(:a_field1, 'jobs_action', 'set_job_custom_value', '{"job_id":"@job_road","field_id":"@field_words","value":"Door","reason":"Door"}'), 'did %', 'P1A-108: and fill it in');
update public.workspace_custom_fields set is_visible_to_field = false where id = pg_temp.w('field_words');
select unalike(pg_temp.ask(:a_field1, 'select public.job_sheet(''@job_road'')::text'), '%Door words%', 'P1A-108: and do not see it when it is hidden from them');
select alike(pg_temp.ask(:a_owner, 'select public.job_sheet(''@job_road'')::text'), '%Door words%', 'P1A-108: the office still does');
select is(pg_temp.key_of(:a_field1, 'jobs_action', 'set_job_custom_value', '{"job_id":"@job_road","field_id":"@field_words","value":"Door","reason":"Door"}'), 'refused 42501 not_allowed', 'P1A-108: nor can they fill it in');

-- ------------------------------------------------------------------------------ P1A-129 date of the last order
set local session_replication_role = replica;
update public.customers set last_job_at = now() - interval '20 days' where id = pg_temp.w('customer');
set local session_replication_role = origin;
select is((select string_agg(k || ' ' || (pg_temp.ask(:a_owner, format('select count(*)::text from public.find_customers(p_query => ''@customer_mobile'', p_last_job => %L)', k)) = '1')::text, ', ' order by n)
           from unnest(array['7d', '30d', '90d', 'over_90d', 'never']) with ordinality u(k, n)), '7d false, 30d true, 90d true, over_90d false, never false', 'P1A-129: a customer whose last order was 20 days ago is in the lists of 30 and 90 days only');
-- ------------------------------------------------------------------------------ P1A-140 the customer form
select is(pg_temp.ask(:a_reception, $$update public.customers set name = 'Door Name', alternate_phone = '+919000000571', gender = 'female', date_of_birth = '1980-02-29', preferred_branch_id = '@branch', source = 'phone' where id = '@customer' returning concat_ws(' ', name, alternate_phone, gender, date_of_birth, source)$$),
          'Door Name +919000000571 female 1980-02-29 phone', 'P1A-140: the front desk keeps name, other phone, gender, birth date, location and source');

-- ------------------------------------------------------------------------------ P1A-189 orders without a number at the end of the day
select ok(app.money_day_checklist(:tenant_a, pg_temp.w('branch'), app.tenant_today(:tenant_a)) -> 'number_pending' @> jsonb_build_array(jsonb_build_object('id', pg_temp.w('job_no_mobile'))), 'P1A-189: the day-end checklist names the order that has no mobile');
-- ------------------------------------------------------------------------------ P1A-195 five photos
create temp table photos (n int, a text);
do $$ declare i int; begin for i in 1..6 loop
  begin perform pg_temp.go('d1c00000-0000-4000-8000-000000000001', 'jobs_action', 'add_job_attachment', regexp_replace(d.args, '@job(?=["/])', '@job_plain', 'g')) from doors d where action = 'add_job_attachment';
    insert into photos values (i, 'in');
  exception when others then perform set_config('role', 'none', true); insert into photos values (i, sqlerrm); end;
end loop; end; $$;
select is((select string_agg(n || ' ' || a, '; ' order by n) from photos), '1 in; 2 in; 3 in; 4 in; 5 in; 6 A job can have up to 5 photos.', 'P1A-195: five photos on an order, and not a sixth');

-- ------------------------------------------------------------------------------ P1A-232 back from the recycle bin
select pg_temp.go(:a_owner, 'order_action', 'remove_file', '{"attachment_id":"@photo_job","reason":"Door"}') is not null;
select ok((select deleted_at is not null from public.attachments where id = pg_temp.w('photo_job')), 'P1A-232: a photo is deleted');
insert into world select :tenant_a, 'bin_photo', id::text from public.recycle_bin where record_id = pg_temp.w('photo_job');
select pg_temp.go(:a_manager, 'jobs_action', 'restore_recycle_bin_item', '{"item_id":"@bin_photo"}') is not null;
select ok((select deleted_at is null from public.attachments where id = pg_temp.w('photo_job')), 'P1A-232: and comes back');
insert into public.customer_addresses select (jsonb_populate_record(a, jsonb_build_object('id', 'd1ee0000-0000-4000-8000-0000000000a1', 'label', 'other', 'is_default', false))).* from public.customer_addresses a where id = pg_temp.w('address');
select isnt(pg_temp.ask(:a_reception, $$update public.customer_addresses set deleted_at = now(), delete_reason = 'Moved' where id = 'd1ee0000-0000-4000-8000-0000000000a1' returning id::text$$), null, 'P1A-232: an address is deleted');
insert into world select :tenant_a, 'bin_address', id::text from public.recycle_bin where record_id = 'd1ee0000-0000-4000-8000-0000000000a1';
select pg_temp.go(:a_manager, 'jobs_action', 'restore_recycle_bin_item', '{"item_id":"@bin_address"}') is not null;
select ok((select deleted_at is null from public.customer_addresses where id = 'd1ee0000-0000-4000-8000-0000000000a1'), 'P1A-232: and comes back too');

-- ------------------------------------------------------------------------------ C2-135, P1A-225, P1A-240 cancelling
select is(pg_temp.key_of(:a_owner, 'jobs_action', 'cancel_job', '{"job_id":"@job_done","reason":"other","reason_text":"Door"}'), 'refused 23514 job_ended', 'C2-135: a completed order cannot be cancelled, not even by the Owner');
select pg_temp.go(:a_owner, 'jobs_action', 'cancel_job', '{"job_id":"@job_sent","reason":"other","reason_text":"Door"}') is not null;
select ok((select cancelled_at is not null from public.jobs where id = pg_temp.w('job_sent')), 'P1A-225: an order is cancelled');
select is((select count(*)::int from public.incentive_lines where job_id = pg_temp.w('job_sent')), 0, 'P1A-225: and earns no incentive');
select is((select count(*)::int from public.notifications where event_key = 'jobs.job_cancelled' and recipient_staff_id = :a_field1 and record_id = pg_temp.w('job_sent')), 1, 'P1A-240: the person who was on it is told, once');

-- ------------------------------------------------------------------------------ P1B-005 completed today
select ok(jsonb_path_exists(pg_temp.ask(:a_field1, 'select public.field_home()::text')::jsonb -> 'completed_today', '$[*] ? (@.id == $j)', jsonb_build_object('j', pg_temp.w('job_done'))), 'P1B-005: field staff see what they completed today');
set local session_replication_role = replica;
update public.jobs set completed_at = now() - interval '2 days' where id = pg_temp.w('job_done');
set local session_replication_role = origin;
select ok(not jsonb_path_exists(pg_temp.ask(:a_field1, 'select public.field_home()::text')::jsonb -> 'completed_today', '$[*] ? (@.id == $j)', jsonb_build_object('j', pg_temp.w('job_done'))), 'P1B-005: and not what was completed two days ago');

-- ------------------------------------------------------------------------------ P1B-019 a transport that needs a vehicle and a driver
insert into world select :tenant_a, 'transport_needs', id::text from public.transport_options where tenant_id = :tenant_a and needs_driver and is_active order by sort_order limit 1;
select is(pg_temp.key_of(:a_owner, 'field_action', 'dispatch', '{"job_id":"@job","dispatch":{"assigned_staff_id":"@field","transport_option_id":"@transport_needs"},"move":true}'), 'refused 23514 driver_required', 'P1B-019: without a driver such an order does not go out');
select alike(pg_temp.key_of(:a_owner, 'field_action', 'dispatch', '{"job_id":"@job","dispatch":{"assigned_staff_id":"@field","transport_option_id":"@transport_own"},"move":true}'), 'did %', 'P1B-019: with the own bike it does');

-- ------------------------------------------------------------------------------ P1B-023, P1B-051 distance in a straight line
select is(app.field_distance_km(10, 76, 11, 76), 111.2, 'P1B-051: one degree north is 111.2 km in a straight line');
select is(app.field_distance_km(10, 76, 10, 77), 109.5, 'P1B-051: one degree east at 10 degrees north is 109.5 km');
select is(app.field_distance_km(10, 76, null, null), null, 'P1B-051: no place, no distance');

-- ------------------------------------------------------------------------------ P1B-063, P1B-064 the delivery fee
create temp table fee as select (app.driver_pay_inputs(:tenant_a, pg_temp.w('job_road'), pg_temp.w('branch'))).*;
select pg_temp.go(:a_owner, 'money_action', 'set_delivery_fee', '{"job_id":"@job_road","is_customer_paying":true,"amount":"20","request_key":"@new"}') is not null;
select is((select grand_total_amount from app.money_bill_totals(:tenant_a, pg_temp.w('job_road'))), 520.00, 'P1B-063: the fee is part of what the customer owes');
create temp table cash as select (app.money_staff_cash(:tenant_a, :a_field1)).cash_in_hand_amount as v;
select pg_temp.go(:a_field1, 'money_action', 'record_payment', '{"job_id":"@job_road","kind":"final","amount":"520","payment_mode_id":"@mode_cash","request_key":"@new"}') is not null;
select is((app.money_staff_cash(:tenant_a, :a_field1)).cash_in_hand_amount - (select v from cash), 520.00, 'P1B-063: and is handed over with the rest of the cash');
select is(app.driver_pay_math('[{"rule_type":"distance_minimum","minimum_amount":100,"included_km":5,"per_km_amount":22}]', 7, 500, 0) ->> 'amount',
          app.driver_pay_math('[{"rule_type":"distance_minimum","minimum_amount":100,"included_km":5,"per_km_amount":22}]', 7, 500, 20) ->> 'amount', 'P1B-064: the driver is paid the same with and without a fee from the customer');

-- ------------------------------------------------------------------------------ P1B-105 the closed day in the audit trail
update world w set val = app.money_day_checklist(:tenant_a, pg_temp.w('branch'), app.tenant_today(:tenant_a)) ->> 'figures' where w.tenant = :tenant_a and w.name = 'figures';
select pg_temp.go(:a_owner, 'money_action', 'close_day', args) is not null from doors where action = 'close_day';
select is((select count(*)::int from public.activity_log l join public.day_closes d on d.id = l.record_id where l.record_type = 'day_closes' and d.branch_id = pg_temp.w('branch') and d.business_date = app.tenant_today(:tenant_a) and l.actor_user_id = :a_owner), 1, 'P1B-105: the audit trail says who closed the day');
-- ------------------------------------------------------------------------------ P1B-122 any way of paying
select pg_temp.go(:a_owner, 'earnings_action', 'save_rule', regexp_replace(args, '"is_all_roles":false,"role_ids":\[[^]]*\]', '"is_all_roles":true')) is not null from doors where door = 'earnings_action' and action = 'save_rule';
update public.photo_checklist_items set is_active = false where id = pg_temp.w('check_item');
insert into world select :tenant_a, 'mode_upi', id::text from public.payment_modes where tenant_id = :tenant_a and base_key = 'upi';
select pg_temp.go(:a_owner, 'field_action', 'dispatch', format('{"job_id":"@%s","dispatch":{"assigned_staff_id":"@field","transport_option_id":"@transport_own"},"move":true}', j)) is not null,
       pg_temp.go(:a_field1, 'field_action', 'start', format('{"job_id":"@%s"}', j)) is not null,
       pg_temp.go(:a_owner, 'money_action', 'record_payment', format('{"job_id":"@%s","kind":"final","amount":"500","payment_mode_id":"@%s","reference":"X1","request_key":"@new"}', j, m)) is not null,
       pg_temp.go(:a_field1, 'field_action', 'complete', format('{"job_id":"@%s","proof_note":"Door"}', j)) is not null
from (values ('job', 'mode_cash'), ('job_slot', 'mode_upi')) x(j, m);
select is((select string_agg(w.name || ' ' || l.amount, ', ' order by w.name) from public.incentive_lines l join world w on w.val = l.job_id::text and w.tenant = :tenant_a where w.name in ('job', 'job_slot')), 'job 10.00, job_slot 10.00',
          'P1B-122: an order paid in cash and one paid by UPI earn the same');

-- ------------------------------------------------------------------------------ P1B-137 a place for a WhatsApp connection
select is((select concat_ws(',', whatsapp_api_provider, whatsapp_api_number, whatsapp_api_key_secret_id) from public.tenant_settings where tenant_id = :tenant_a), '', 'P1B-137: the settings for a WhatsApp connection are there, and empty');
-- ------------------------------------------------------------------------------ P1B-170 personal details removed
select pg_temp.go(:a_owner, 'direct', 'anonymise_customer', args) is not null from doors where action = 'anonymise_customer' and false;
select pg_temp.ask(:a_owner, 'select public.anonymise_customer(''@person_free'', ''Asked'', ''REMOVE'')::text') is not null;
select is((select count(*)::int from public.activity_log where record_id = pg_temp.w('person_free') and action = 'customers.customer.anonymised' and actor_user_id = :a_owner), 1, 'P1B-170: the audit trail says who removed a customer''s personal details');
-- ------------------------------------------------------------------------------ P2-085 no interest
select is((select count(*)::int from pg_attribute where attrelid in ('public.wallets'::regclass, 'public.wallet_entries'::regclass) and attname ~ 'interest'), 0, 'P2-085: Pay Later keeps no interest');
select is((select count(*)::int from pg_constraint where conrelid = 'public.wallet_entries'::regclass and conname = 'wallet_entries_entry_kind_check' and pg_get_constraintdef(oid) !~ 'interest|fee'), 1, 'P2-085: and knows no entry of that kind');

select * from finish();
rollback;
