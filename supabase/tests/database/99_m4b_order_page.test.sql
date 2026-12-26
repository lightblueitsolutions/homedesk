-- M4B, card TC-P22M4-01 (DL-5901..5907): the order page tells the whole story of one order.
-- Staff notes, history with old and new values, the customer's flags, the kept-for-later reason,
-- taking away a wrong photo, and "Do not pay the driver any extra charge".
begin;
\ir _fixtures.psql

select plan(100);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- As the server would: the answer's data, or {"refused": <rule key or error code>}.
create function pg_temp.act(p_door text, p_session uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_out jsonb;
begin
  execute format('select public.%I($1, $2, $3, $4)', p_door) into v_out
  using p_session, '198.51.100.40'::inet, p_action, p_args;
  return coalesce(v_out -> 'data', '{}');
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end);
end;
$$;

-- What a signed-in person gets from public.job_extras.
create function pg_temp.extras(p_user uuid, p_job uuid, p_history boolean default true) returns jsonb
language plpgsql as $$
declare v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v_out := public.job_extras(p_job, p_history);
  reset role;
  return v_out;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:a_field1) as field1,
       pg_temp.session_of(:a_field2) as field2, pg_temp.session_of(:b_owner) as b_owner,
       pg_temp.session_of(:a_cashier) as cashier;
grant select on s to authenticated, service_role;

create temp table o (job uuid, customer uuid);
grant select on o to authenticated;
with e as (
  select pg_temp.act('jobs_action', s.reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd), 'mobile', '9811100081',
    'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes', 'requested_window', '10 to 11',
    'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) as r from s
)
insert into o select (r -> 'jobs' -> 0 ->> 'id')::uuid, (r ->> 'customer_id')::uuid from e;
select ok((select job from o) is not null, 'an order to work on');
select is(pg_temp.act('jobs_action', (select reception from s), 'confirm_pending_lead', jsonb_build_object('job_id', (select job from o))) ->> 'refused',
  null, 'and confirmed');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
values (:tenant_a, (select job from o), :a_field1, 'assigned', :a_owner);

-- ---------------------------------------------------------------- 1. who can call what
select ok(not has_function_privilege('authenticated', 'public.order_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in people cannot call the server door themselves');
select ok(has_function_privilege('service_role', 'public.order_action(uuid, inet, text, jsonb)', 'execute'), 'the server can');
select ok(not has_function_privilege('anon', 'public.job_extras(uuid, boolean)', 'execute'), 'nobody without a sign-in reads the extras');
select ok(not has_table_privilege('authenticated', 'public.job_notes', 'insert')
          and not has_table_privilege('authenticated', 'public.job_notes', 'update')
          and not has_table_privilege('authenticated', 'public.job_notes', 'delete'), 'notes are written through the server only');
select ok(not has_table_privilege('authenticated', 'public.job_value_changes', 'insert')
          and not has_table_privilege('authenticated', 'public.job_value_changes', 'update')
          and not has_table_privilege('authenticated', 'public.job_value_changes', 'delete'), 'and so is the record of old and new values');
select throws_ok($$ select public.keyed_action('order_action', (select reception from s), null, 'no_such_thing', '{}', gen_random_uuid()::text) $$,
  '22023', null, 'the one-time-key door knows the new door, which refuses an unknown action');

-- ---------------------------------------------------------------- 2. staff notes (P1A-202)
create temp table n (id uuid, who text);
insert into n select (pg_temp.act('order_action', s.reception, 'add_note', jsonb_build_object('job_id', o.job, 'body', '  Gate code is 4 bells  ')) #>> '{}')::uuid, 'reception' from s, o;
insert into n select (pg_temp.act('order_action', s.field1, 'add_note', jsonb_build_object('job_id', o.job, 'body', 'Dog in the yard')) #>> '{}')::uuid, 'field1' from s, o;
select is((select count(*)::int from public.job_notes where job_id = (select job from o)), 2, 'the desk and the person on the order both write notes');
select is((select body from public.job_notes where id = (select id from n where who = 'reception')), 'Gate code is 4 bells', 'without the spaces around it');
select is(pg_temp.act('order_action', (select reception from s), 'add_note', jsonb_build_object('job_id', (select job from o), 'body', '   ')) ->> 'refused',
  'note_required', 'an empty note is refused');
select is(pg_temp.act('order_action', (select reception from s), 'add_note', jsonb_build_object('job_id', (select job from o), 'body', repeat('x', 1001))) ->> 'refused',
  'note_too_long', 'and so is one over 1000 letters');
select is(pg_temp.act('order_action', (select field2 from s), 'add_note', jsonb_build_object('job_id', (select job from o), 'body', 'Hello')) ->> 'refused',
  'not_found', 'field staff who are not on the order cannot write on it');
select is(pg_temp.act('order_action', (select b_owner from s), 'add_note', jsonb_build_object('job_id', (select job from o), 'body', 'Hello')) ->> 'refused',
  'not_found', 'another company cannot either');
alter table public.job_notes disable trigger job_notes_row_defaults;
update public.job_notes set created_at = now() - interval '1 minute' where id = (select id from n where who = 'reception');
alter table public.job_notes enable trigger job_notes_row_defaults;
select is(jsonb_array_length(pg_temp.extras(:a_field1, (select job from o)) -> 'notes'), 2, 'the person on the order reads the notes');
select is(pg_temp.extras(:a_field2, (select job from o)), null, 'someone who cannot see the order gets nothing');
select is(pg_temp.extras(:b_owner, (select job from o)), null, 'another company gets nothing');
select is(pg_temp.extras(:a_field1, (select job from o)) -> 'notes' -> 0 ->> 'can_remove', 'true', 'newest first, and the writer may take it away');
select is(pg_temp.extras(:a_field1, (select job from o)) -> 'notes' -> 1 ->> 'can_remove', 'false', 'but not the note of somebody else');
select is((select new_values ->> 'body' from public.activity_log where record_type = 'job_notes' and action = 'jobs.note.created' and record_id = (select id from n where who = 'reception')),
  '[hidden]', 'the activity log says that a note was written, not what it says');

select is(pg_temp.act('order_action', (select field1 from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', 'x')) ->> 'refused',
  'not_allowed', 'a colleague cannot take away a note');
select is(pg_temp.act('order_action', (select reception from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', ' ')) ->> 'refused',
  'reason_required', 'a reason is needed');
alter table public.job_notes disable trigger job_notes_row_defaults;
update public.job_notes set created_at = now() - interval '25 hours' where id = (select id from n where who = 'reception');
alter table public.job_notes enable trigger job_notes_row_defaults;
select is(pg_temp.act('order_action', (select reception from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', 'Wrong order')) ->> 'refused',
  'not_allowed', 'after a day the writer cannot take it away');
select is(pg_temp.act('order_action', (select b_owner from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', 'x')) ->> 'refused',
  'not_found', 'another company does not find it');
select is(pg_temp.act('order_action', (select manager from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', 'Wrong order')) ->> 'refused',
  null, 'the branch manager can');
select is(jsonb_array_length(pg_temp.extras(:a_owner, (select job from o)) -> 'notes'), 1, 'it is gone from the page');
select is((select record_table from public.recycle_bin where record_id = (select id from n where who = 'reception') and restored_at is null),
  'job_notes', 'and waits in the recycle bin');
select is(pg_temp.act('order_action', (select manager from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'reception'), 'reason', 'again')) ->> 'refused',
  'already_removed', 'it cannot be taken away twice');
select is(pg_temp.act('jobs_action', (select owner from s), 'restore_recycle_bin_item',
    jsonb_build_object('item_id', (select id from public.recycle_bin where record_id = (select id from n where who = 'reception') and restored_at is null))) ->> 'refused',
  null, 'the Owner brings it back');
select is(jsonb_array_length(pg_temp.extras(:a_owner, (select job from o)) -> 'notes'), 2, 'and it is on the page again');

-- ---------------------------------------------------------------- 3. the customer's flags (P1A-192)
insert into public.flag_types (id, tenant_id, name, tone) values ('d1f10000-0000-4000-8000-0000000000f1', :tenant_a, 'Gate locked', 'danger');
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by)
values (:tenant_a, (select customer from o), 'd1f10000-0000-4000-8000-0000000000f1', :a_owner);
select is(pg_temp.extras(:a_field1, (select job from o)) -> 'flags' -> 0 ->> 'name', 'Gate locked', 'the person on the order sees the customer''s flag');
select is(pg_temp.extras(:a_reception, (select job from o)) -> 'flags' -> 0 ->> 'tone', 'danger', 'and so does the desk, in its colour');
update public.flag_types set is_active = false where id = 'd1f10000-0000-4000-8000-0000000000f1';
select is(jsonb_array_length(pg_temp.extras(:a_field1, (select job from o)) -> 'flags'), 0, 'a flag that the company switched off is not shown');
update public.flag_types set is_active = true where id = 'd1f10000-0000-4000-8000-0000000000f1';
update public.customer_flags set removed_at = now(), removed_by = :a_owner, remove_reason = 'Fixed' where customer_id = (select customer from o);
select is(jsonb_array_length(pg_temp.extras(:a_reception, (select job from o)) -> 'flags'), 0, 'a removed flag is not shown');

-- ---------------------------------------------------------------- 4. history with old and new values (P1A-203)
update public.jobs set needs_text = 'Three boxes', requested_window = '4 to 5' where id = (select job from o);
insert into public.workspace_custom_fields (id, tenant_id, workspace_id, label, field_type, is_visible_to_field) values
  ('d1f20000-0000-4000-8000-000000000001', :tenant_a, :ws_pd, 'Door colour', 'text', true),
  ('d1f20000-0000-4000-8000-000000000002', :tenant_a, :ws_pd, 'Office only', 'text', false);
select is(pg_temp.act('jobs_action', (select reception from s), 'set_job_custom_value', jsonb_build_object('job_id', (select job from o),
  'field_id', 'd1f20000-0000-4000-8000-000000000001', 'value', 'Blue')) ->> 'refused', null, 'a detail is filled');
select is(pg_temp.act('jobs_action', (select reception from s), 'set_job_custom_value', jsonb_build_object('job_id', (select job from o),
  'field_id', 'd1f20000-0000-4000-8000-000000000001', 'value', 'Green')) ->> 'refused', null, 'then changed');
select is(pg_temp.act('jobs_action', (select reception from s), 'set_job_custom_value', jsonb_build_object('job_id', (select job from o),
  'field_id', 'd1f20000-0000-4000-8000-000000000002', 'value', 'Secret')) ->> 'refused', null, 'and one the field staff may not see');

create function pg_temp.hist(p_user uuid, p_kind text, p_what text) returns setof jsonb
language sql as $$
  select h from jsonb_array_elements(pg_temp.extras(p_user, (select job from o)) -> 'history') h
  where h ->> 'kind' = p_kind and (p_what is null or h ->> 'what' = p_what)
$$;
select is((select h ->> 'old' || ' > ' || (h ->> 'new') from pg_temp.hist(:a_reception, 'change', 'needs_text') h), 'Two boxes > Three boxes',
  'what is needed: old and new words');
select is((select h ->> 'old' || ' > ' || (h ->> 'new') from pg_temp.hist(:a_reception, 'change', 'requested_window') h), '10 to 11 > 4 to 5', 'the time window too');
select is((select string_agg(coalesce(h ->> 'old', '-') || ' > ' || (h ->> 'new'), ', ' order by h ->> 'new') from pg_temp.hist(:a_reception, 'change', 'custom') h where h ->> 'label' = 'Door colour'),
  '- > Blue, Blue > Green', 'the company''s own details as well');
select is((select count(*)::int from pg_temp.hist(:a_reception, 'change', 'custom') h where h ->> 'label' = 'Office only'), 1, 'the desk sees a change of an office detail');
select is((select count(*)::int from pg_temp.hist(:a_field1, 'change', 'custom') h where h ->> 'label' = 'Office only'), 0, 'field staff do not, as on the page');
select is((select h ->> 'name' from pg_temp.hist(:a_reception, 'staff', 'added') h), (select full_name from public.staff_profiles where id = :a_field1), 'who was put on the order');
select ok(exists (select 1 from pg_temp.hist(:a_reception, 'stage', null) h where h ->> 'event' = 'confirmed'), 'the stage moves are still there');
select is((select count(*)::int from pg_temp.hist(:a_reception, 'note', 'added') h), 2, 'and the notes');
select is((select count(*)::int from pg_temp.hist(:a_reception, 'note', 'removed') h), 1, 'one of which was taken away');
select is((select h ->> 'reason' from pg_temp.hist(:a_reception, 'note', 'removed') h), 'Wrong order', 'with the reason');
select is((select h ->> 'by' from pg_temp.hist(:a_owner, 'note', 'restored') h), (select full_name from public.staff_profiles where id = :a_owner), 'and brought back by the Owner');

update public.jobs set requested_on = requested_on + 1 where id = (select job from o);
select is((select (h ->> 'new')::date - (h ->> 'old')::date from pg_temp.hist(:a_reception, 'change', 'requested_on') h), 1, 'the requested day, old and new');

select is((select count(*)::int from pg_temp.hist(:a_reception, 'bill', null) h), 0, 'no money yet');
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select :tenant_a, j.branch_id, j.id, j.id, 'invoice', 'INV-81', 250, current_date, gen_random_uuid(), :a_owner from public.jobs j where j.id = (select job from o);
select is((select h ->> 'amount' from pg_temp.hist(:a_owner, 'bill', 'invoice') h), '250.00', 'the bill entered');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area, is_active, created_by)
values (:tenant_a, :a_manager, :a_branch_parent, 'money', true, :a_owner)
on conflict do nothing;
select is((select count(*)::int from pg_temp.hist(:a_manager, 'bill', null) h), 0, 'is not told to somebody whose Money is off there');
-- A photo of the bill is money too (DL-5902): the same people see that it was added or taken away.
insert into public.attachments (id, tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by, deleted_at, deleted_by, delete_reason)
select 'd1f20000-0000-4000-8000-000000000081', :tenant_a, j.customer_id, j.id, 'invoice_photo', :tenant_a || '/history-bill.jpg', 'bill.jpg', 'image/jpeg', 1000, :a_reception,
       now(), :a_manager, 'Wrong bill' from public.jobs j where j.id = (select job from o);
select is((select string_agg(h ->> 'what' || coalesce(': ' || (h ->> 'reason'), ''), ', ' order by h ->> 'what') from pg_temp.hist(:a_owner, 'file', null) h where h ->> 'purpose' = 'invoice_photo'),
  'added, removed: Wrong bill', 'a photo of the bill: added, and taken away with the reason');
select is((select count(*)::int from pg_temp.hist(:a_manager, 'file', null) h where h ->> 'purpose' = 'invoice_photo'), 0, 'also not told to somebody whose Money is off there');
insert into public.short_payments (tenant_id, branch_id, job_id, bill_id, amount, reason, business_date, request_key, created_by)
select :tenant_a, j.branch_id, j.id, j.id, 50, 'Pays the rest tomorrow', current_date, gen_random_uuid(), :a_owner from public.jobs j where j.id = (select job from o);
select is((select h ->> 'amount' || ': ' || (h ->> 'reason') from pg_temp.hist(:a_owner, 'bill', 'short') h), '50.00: Pays the rest tomorrow', 'the customer paid less, how much is left and why');
select is((select count(*)::int from pg_temp.hist(:a_manager, 'bill', 'short') h), 0, 'and that is money as well');
select is(jsonb_typeof(pg_temp.extras(:a_owner, (select job from o), false) -> 'history'), 'null', 'the phone page does not ask for the history');

-- An order changed before this record began: said to be changed, with no words.
select set_config('request.jwt.claims', '', true);
select app.log_activity(:tenant_a, 'jobs.job.updated', 'jobs', (select job from o), :a_branch_parent,
  '{"proof_note": "[hidden]"}', '{"proof_note": "[hidden]"}');
select is((select h ->> 'is_hidden' from pg_temp.hist(:a_owner, 'change', 'proof_note') h), 'true', 'an older change without its words is still listed');

-- ---------------------------------------------------------------- 5. extra charge (P1B-027)
select is(pg_temp.extras(:a_owner, (select job from o)) ->> 'is_customer_paying_delivery', 'false', 'no delivery fee yet');
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, true, 40, current_date, gen_random_uuid(), :a_owner, now() + interval '1 second' from public.jobs j where j.id = (select job from o);
select is(pg_temp.extras(:a_owner, (select job from o)) ->> 'is_customer_paying_delivery', 'true', 'the customer pays for the delivery');
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, false, 0, 'Free', current_date, gen_random_uuid(), :a_owner, now() + interval '2 seconds' from public.jobs j where j.id = (select job from o);
select is(pg_temp.extras(:a_owner, (select job from o)) ->> 'is_customer_paying_delivery', 'false', 'switched off again: the newest counts');

insert into public.external_drivers (id, tenant_id, name, phone, vehicle_number) values ('d1f30000-0000-4000-8000-000000000001', :tenant_a, 'Ravi Outside', '+919811100099', 'KL01AB1234');
insert into public.external_driver_branches (tenant_id, driver_id, branch_id) values (:tenant_a, 'd1f30000-0000-4000-8000-000000000001', :a_branch_parent);
update public.jobs set external_driver_id = 'd1f30000-0000-4000-8000-000000000001' where id = (select job from o);
create temp table m as
select pg_temp.act('messaging_action', (select owner from s), 'open_template', jsonb_build_object('job_id', (select job from o),
  'template_id', (select id from public.message_templates where tenant_id = :tenant_a and workspace_id = :ws_pd and when_used = 'dispatched_tracking' and is_active))) as r;
select is((select r ->> 'refused' from m), null, 'the dispatch message can be sent for an outside driver');
select is((select r ->> 'extra_charge_notice' from m), 'true', 'and asks for the extra charge line');
select ok((select r ->> 'text' from m) not like '%tracking link%', 'the sentence with the tracking link is left out: outside drivers have none');
select ok((select r ->> 'text' from m) like '%Ravi Outside%', 'and it names the driver who is coming');
select is((select r ->> 'tracking_token' from m), null, 'no link is made');
savepoint own_words;
-- Only the part with the link goes; the rest of a company's own words stays.
create function pg_temp.worded(p_text text) returns text language plpgsql as $$
declare v_id uuid := (select id from public.message_templates where tenant_id = 'd1000000-0000-4000-8000-000000000000' and workspace_id = 'd1a00000-0000-4000-8000-000000000001' and when_used = 'dispatched_tracking' and is_active);
begin
  update public.message_templates set message_text = p_text where id = v_id;
  return pg_temp.act('messaging_action', (select owner from s), 'open_template', jsonb_build_object('job_id', (select job from o), 'template_id', v_id)) ->> 'text';
end;
$$;
select is(pg_temp.worded('Hello! {staff name} is on the way, follow here: {tracking link}'), 'Hello! Ravi Outside is on the way', 'a clause at the end');
select is(pg_temp.worded('Hello! {staff name} is on the way. Track here: {tracking link}. Thank you.'), 'Hello! Ravi Outside is on the way. Thank you.', 'a sentence in the middle');
select is(pg_temp.worded('Track here: {tracking link}, {staff name} is coming.'), 'Ravi Outside is coming.', 'a clause at the start');
select is(pg_temp.worded(E'{staff name} is coming.\n{tracking link}'), 'Ravi Outside is coming.', 'a line of its own');
select is(pg_temp.worded('{tracking link}'), null, 'a message of nothing else is refused');
rollback to savepoint own_words;
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, true, 40, current_date, gen_random_uuid(), :a_owner, now() + interval '3 seconds' from public.jobs j where j.id = (select job from o);
select is(pg_temp.act('messaging_action', (select owner from s), 'open_template', jsonb_build_object('job_id', (select job from o),
  'template_id', (select id from public.message_templates where tenant_id = :tenant_a and workspace_id = :ws_pd and when_used = 'dispatched_tracking' and is_active))) ->> 'extra_charge_notice',
  'false', 'with a delivery fee the line is not asked for');

-- ---------------------------------------------------------------- 6. kept for later (P1A-180)
select is(pg_temp.act('jobs_action', (select reception from s), 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_pd), 'mobile', '9811100082', 'customer_name', 'Later Example',
    'order_source', 'phone', 'needs_text', 'One box', 'is_deferred', true, 'defer_reason', 'other', 'call_back_on', current_date + 3,
    'new_address', jsonb_build_object('address_text', '9 Sample Road', 'pin_code', '682020')))) ->> 'refused',
  'defer_words_required', '"Other" needs words, said plainly');

-- ---------------------------------------------------------------- 7. a wrong photo (P1A-233)
create function pg_temp.photo(p_purpose text, p_by uuid) returns uuid
language plpgsql as $$
declare v uuid := gen_random_uuid(); v_path text;
begin
  v_path := 'd1000000-0000-4000-8000-000000000000/customers/' || (select customer from o) || '/jobs/' || (select job from o) || '/' || v || '.jpg';
  insert into public.attachments (id, tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
  values (v, 'd1000000-0000-4000-8000-000000000000', (select customer from o), (select job from o), p_purpose, v_path, 'x.jpg', 'image/jpeg', 1000, p_by);
  insert into storage.objects (bucket_id, name, metadata) values ('attachments', v_path, '{"size": 1000}');
  return v;
end;
$$;
create temp table p as select pg_temp.photo('job_photo', :a_reception) as photo, pg_temp.photo('proof_of_delivery', :a_field1) as proof,
                              pg_temp.photo('verification_photo', :a_reception) as verify;
select is(pg_temp.act('order_action', (select field1 from s), 'remove_file', jsonb_build_object('attachment_id', (select photo from p), 'reason', 'x')) ->> 'refused',
  'not_allowed', 'a colleague cannot take away the photo of somebody else');
select is(pg_temp.act('order_action', (select reception from s), 'remove_file', jsonb_build_object('attachment_id', (select photo from p), 'reason', '')) ->> 'refused',
  'reason_required', 'a reason is needed');
select is(pg_temp.act('order_action', (select b_owner from s), 'remove_file', jsonb_build_object('attachment_id', (select photo from p), 'reason', 'x')) ->> 'refused',
  'not_found', 'another company does not find it');
select is((select string_agg(x.v, ',' order by x.v) from jsonb_array_elements_text(pg_temp.extras(:a_reception, (select job from o)) -> 'removable_files') x(v)),
  (select string_agg(x.v, ',' order by x.v) from (values ((select photo::text from p)), ((select verify::text from p))) x(v)), 'the page is told which ones this person may take away');
select is(pg_temp.act('order_action', (select reception from s), 'remove_file', jsonb_build_object('attachment_id', (select photo from p), 'reason', 'Wrong order')) ->> 'refused',
  null, 'the person who added it can, while the order is open');
select is((select h ->> 'purpose' || ': ' || (h ->> 'reason') from pg_temp.hist(:a_owner, 'file', 'removed') h where h ->> 'purpose' <> 'invoice_photo'), 'job_photo: Wrong order', 'the history says so');
update public.jobs set completed_at = now(), completed_by = :a_owner, stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'completed')
where id = (select job from o);
update public.workspaces set proof_of_delivery = 'photo' where id = :ws_pd;
select is(pg_temp.act('order_action', (select owner from s), 'remove_file', jsonb_build_object('attachment_id', (select proof from p), 'reason', 'Blurred')) ->> 'refused',
  'photo_last_needed', 'the only proof of a finished order stays until another is added');
select is(pg_temp.act('order_action', (select reception from s), 'remove_file', jsonb_build_object('attachment_id', (select verify from p), 'reason', 'Blurred')) ->> 'refused',
  'not_allowed', 'after the order is finished only a manager or the Owner takes files away');

-- How long "may still correct" lasts: the days after completion for the manager, no end for the Owner.
create temp table p2 as select pg_temp.photo('job_photo', :a_reception) as late, pg_temp.photo('job_photo', :a_reception) as cancelled, pg_temp.photo('job_photo', :a_reception) as cancelled2;
update public.jobs set completed_at = now() - interval '8 days' where id = (select job from o);
select is(pg_temp.act('order_action', (select manager from s), 'remove_file', jsonb_build_object('attachment_id', (select late from p2), 'reason', 'Late')) ->> 'refused',
  'not_allowed', 'the manager can correct a finished order for the days the company allows');
select is(pg_temp.act('order_action', (select owner from s), 'remove_file', jsonb_build_object('attachment_id', (select late from p2), 'reason', 'Shows Asha Example')) ->> 'refused',
  null, 'the Owner at any time');
select is((select count(*)::int from public.activity_log where record_id = (select late from p2) and new_values::text like '%Asha%'), 0,
  'the typed reason stays out of the activity log');
update public.jobs set completed_at = null, completed_by = null, cancelled_at = now() - interval '30 days', cancelled_by = :a_owner, cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'cancelled') where id = (select job from o);
select is(pg_temp.act('order_action', (select reception from s), 'remove_file', jsonb_build_object('attachment_id', (select cancelled from p2), 'reason', 'x')) ->> 'refused',
  'not_allowed', 'on a cancelled order the desk takes nothing away');
select is(pg_temp.act('order_action', (select manager from s), 'remove_file', jsonb_build_object('attachment_id', (select cancelled from p2), 'reason', 'Wrong')) ->> 'refused',
  null, 'the manager still can');
select is(pg_temp.act('order_action', (select owner from s), 'remove_file', jsonb_build_object('attachment_id', (select cancelled2 from p2), 'reason', 'Wrong')) ->> 'refused',
  null, 'and the Owner');

-- A removed note is gone for everyone who reads the table too.
insert into n select (pg_temp.act('order_action', s.reception, 'add_note', jsonb_build_object('job_id', o.job, 'body', 'For the desk only')) #>> '{}')::uuid, 'gone' from s, o;
select is(pg_temp.act('order_action', (select owner from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'gone'), 'reason', 'Private words')) ->> 'refused', null, 'a private note is taken away');
grant select on n to authenticated;
select pg_temp.login_as(:a_field1);
set local role authenticated;
select is((select count(*)::int from public.job_notes where id = (select id from n where who = 'gone')), 0, 'the person on the order cannot fetch it any more');
select ok((select count(*) from public.job_notes) > 0, 'though the other notes are there');
reset role;

-- ---------------------------------------------------------------- 8. removing a customer's details
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok(format('select public.anonymise_customer(%L, %L, %L)', (select customer from o), 'Asked by the customer', 'REMOVE'), 'the customer''s details are removed');
reset role;
select is((select count(*)::int from public.job_notes where job_id = (select job from o) and (body <> '' or erased_at is null)), 0, 'the notes on the orders go with them');
select is((select count(*)::int from public.job_value_changes where job_id = (select job from o) and (old_value is not null or new_value is not null)), 0, 'and the old and new words');
select is((select count(*)::int from public.recycle_bin where job_id = (select job from o) and delete_reason is not null), 0, 'and why something was taken away');
select is((select count(*)::int from public.attachments where job_id = (select job from o) and delete_reason is not null), 0, 'also for photos');
update public.jobs set needs_text = 'New words' where id = (select job from o);
select is((select count(*)::int from public.job_value_changes where job_id = (select job from o) and (old_value is not null or new_value is not null)), 0,
  'a change made after that keeps no words either');
select is((select count(*)::int from public.job_value_changes where job_id = (select job from o) and what = 'needs_text' and created_at = now()) > 0, true, 'only that there was one');

-- Batch C: someone whose Jobs area is switched off at this location handles nothing of its orders.
insert into n select (pg_temp.act('order_action', s.manager, 'add_note', jsonb_build_object('job_id', o.job, 'body', 'Last one')) #>> '{}')::uuid, 'manager' from s, o;
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area, created_by) values (:tenant_a, :a_manager, :a_branch_parent, 'jobs', :a_owner);
select is(pg_temp.act('order_action', (select manager from s), 'add_note', jsonb_build_object('job_id', (select job from o), 'body', 'Hello')) ->> 'refused',
  'not_found', 'with Jobs off at the location a manager writes no note');
select is(pg_temp.act('order_action', (select manager from s), 'remove_note', jsonb_build_object('note_id', (select id from n where who = 'manager'), 'reason', 'x')) ->> 'refused',
  'not_found', 'takes no note away');
select is(pg_temp.extras(:a_manager, (select job from o)), null, 'and reads none');



select * from finish();
rollback;
