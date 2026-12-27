-- M7, recurring orders: what the pages read, the approval file, the ready messages, the reminder
-- call, and the figures in reports, dashboard and briefing. Who sees what, and what a company that
-- switched the module off still gets: nothing.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql
select no_plan();

create function pg_temp.read(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  execute 'select to_jsonb(' || p_sql || ')' into v;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
create function pg_temp.list(p_user uuid, p jsonb default '{}') returns jsonb language sql as $$ select pg_temp.read(p_user, format('public.recurring_list(%L)', p)) $$;
create function pg_temp.page(p_user uuid, p_plan uuid) returns jsonb language sql as $$ select pg_temp.read(p_user, format('public.recurring_plan_page(%L)', p_plan)) $$;

-- ============================================================================ five plans
-- The fixtures hold one of each company, waiting for its customer; it is not what these tests are about.
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Fixture', next_on = null, due_on = null where status = 'awaiting_confirmation';
update public.follow_up_items set status = 'cancelled', done_at = now(), done_by = created_by where status = 'open';
select pg_temp.confirmed() as active \gset
select pg_temp.act(:a_reception, 'create', pg_temp.form('{"plan_type": "reminder", "address_id": null, "needs_text": "Ask about the refill"}'));
select pg_temp.last_id() as waiting \gset
select pg_temp.confirmed(jsonb_build_object('ends_on', (:'fifth'::date + interval '1 month')::date)) as short \gset
select pg_temp.confirmed() as stopped \gset
select pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'stopped', 'reason', 'On holiday'));
select pg_temp.act(:a_reception, 'create', pg_temp.form('{"customer_id": "d7000000-0000-4000-8000-000000000002", "address_id": "d7100000-0000-4000-8000-000000000002"}'));
select pg_temp.last_id() as no \gset
select pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'no', 'outcome', 'declined', 'declined_reason', 'price', 'call_back_on', :'today'::date + 40));

-- ================================================================================ the list
create temp table l as select pg_temp.list(:a_reception) as v;
select is(v ->> 'total', '6', 'every recurring order of the locations') from l;
select is(v -> 'counts', '{"all": 6, "ending": 0, "awaiting_confirmation": 1, "active": 2, "paused": 1, "expired": 0, "cancelled": 1, "declined": 1}'::jsonb
  || jsonb_build_object('ending', case when (:'fifth'::date + interval '1 month')::date <= :'today'::date + 30 then 1 else 0 end), 'the numbers beside the views') from l;
select is(v -> 'rows' -> 0 ->> 'status', 'awaiting_confirmation', 'first what somebody has to do') from l;
select is(v -> 'rows' -> 0 ->> 'customer_name', 'Plan customer one', 'with the customer') from l;
select isnt(v -> 'rows' -> 0 ->> 'call_id', null, 'and the call that is open') from l;
select is((select r ->> 'next_on' from l, jsonb_array_elements(v -> 'rows') r where r ->> 'id' = :'active'), :'fifth', 'an active one names its next day');
select is((select r ->> 'next_on' from l, jsonb_array_elements(v -> 'rows') r where r ->> 'id' = :'stopped'), null, 'a paused one has none');
select is(pg_temp.list(:a_reception, '{"view": "active"}') ->> 'total', '2', 'one state');
select is(pg_temp.list(:a_reception, '{"plan_type": "reminder"}') ->> 'total', '1', 'one kind');
select is(pg_temp.list(:a_reception, jsonb_build_object('workspace_id', gen_random_uuid())) ->> 'total', '0', 'one workspace');
select is(pg_temp.list(:a_owner, jsonb_build_object('branch_id', :a_branch_child)) ->> 'total', '0', 'one location');
select is(pg_temp.list(:a_reception, '{"search": "customer two"}') ->> 'total', '1', 'by name');
select is(pg_temp.list(:a_reception, '{"search": "70002"}') ->> 'total', '1', 'by number');
select is(pg_temp.list(:a_reception, '{"search": "%"}') ->> 'total', '0', 'a percent sign is only a percent sign');
select is(pg_temp.list(:a_reception, jsonb_build_object('customer_id', :cust2)) ->> 'total', '1', 'of one customer');
select is(pg_temp.list(:a_reception, '{"page": 2}') -> 'rows', '[]'::jsonb, 'a page past the last is empty');
create temp table dl as select pg_temp.list(:a_reception, '{"view": "declined"}') -> 'rows' -> 0 as r;
select is(concat_ws(' ', r ->> 'declined_reason', r ->> 'call_back_on'), 'price ' || (:'today'::date + 40), 'who declined: why, and when to call back') from dl;
select isnt(r ->> 'call_id', null, 'with that call') from dl;
select is((select count(*)::int from jsonb_array_elements(pg_temp.list(:b_owner) -> 'rows') r join public.recurring_plans p on p.id = (r ->> 'id')::uuid where p.tenant_id = :tenant_a), 0, 'another company sees none of them');
select is(pg_temp.list(:a_field2) ->> 'total', '0', 'nor does field staff');
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (:tenant_a, :a_branch_parent, :'fifth', 'Test holiday');
select is((select r ->> 'next_on' from jsonb_array_elements(pg_temp.list(:a_reception) -> 'rows') r where r ->> 'id' = :'active'), (:'fifth'::date + 1)::text, 'a holiday on that day: the next open one');

-- ================================================================================ one plan
select pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'active', 'original_on', (:'fifth'::date + interval '1 month')::date, 'reason', 'Away'));
select pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'active', 'original_on', (:'fifth'::date + interval '2 months')::date, 'new_on', (:'fifth'::date + interval '2 months 3 days')::date, 'reason', 'Later'));
create temp table g as select pg_temp.page(:a_reception, :'active') as v;
select is((select string_agg(d ->> 'state', ' ' order by n) from g, jsonb_array_elements(v -> 'coming') with ordinality e(d, n)), 'planned skipped moved planned planned planned planned', 'the coming dates in order');
select is(concat_ws(' ', v -> 'coming' -> 0 ->> 'original_on', v -> 'coming' -> 0 ->> 'day'), :'fifth' || ' ' || (:'fifth'::date + 1), 'a closed day shows both dates') from g;
select is(concat_ws(' ', v -> 'coming' -> 1 ->> 'reason', v -> 'coming' -> 1 ->> 'by'), 'Away ' || (select full_name from public.staff_profiles where id = :a_reception), 'a skipped one says why and by whom') from g;
select is(v -> 'coming' -> 2 ->> 'day', ((:'fifth'::date + interval '2 months 3 days')::date)::text, 'a moved one its new day') from g;
select is(concat_ws(' ', v ->> 'can_manage', v -> 'customer' ->> 'name', v -> 'address' ->> 'pin_code', v ->> 'more'), 'true Plan customer one 682001 0', 'with customer and address') from g;
select is((select string_agg(h ->> 'change_kind', ',' order by h ->> 'at', h ->> 'change_kind') from g, jsonb_array_elements(v -> 'history') h), 'change_date,confirmed,created,skip_date', 'the whole history');
select is(v -> 'calls' -> 0 ->> 'outcome', 'confirmed', 'the calls') from g;
select ok(not (v -> 'plan') ? 'tenant_id', 'no inner numbers of the company') from g;
select ok(app.run_recurring_orders((:'fifth'::date - 2 + time '09:00') at time zone 'Asia/Kolkata', '1 minute') >= 1, 'the run makes the first order');
select is((select concat_ws(' ', o ->> 'planned_on', o ->> 'requested_on', o ->> 'tag') from jsonb_array_elements(pg_temp.page(:a_reception, :'active') -> 'orders') o), concat_ws(' ', :'fifth', :'fifth'::date + 1, 'new'), 'the order it made, with both dates');
select is(jsonb_array_length(pg_temp.page(:a_reception, :'active') -> 'coming'), 6, 'which is no longer among the coming ones');
select is(pg_temp.page(:a_field2, :'active'), null, 'field staff cannot open it');
select is(pg_temp.page(:b_owner, :'active'), null, 'nor another company');
select is(pg_temp.page(:a_cashier, :'active') ->> 'can_manage', 'false', 'the cashier sees the order list, and changes nothing here');
select is((pg_temp.page(:a_reception, :'no') -> 'coming')::text, '[]', 'an ended one has no coming dates');
update public.customer_addresses set deleted_at = now(), deleted_by = :a_owner, delete_reason = 'Moved' where id = :addr;
select is(pg_temp.page(:a_reception, :'active') ->> 'unfit', 'address_gone', 'the page says why no order can be made');
update public.customer_addresses set deleted_at = null, deleted_by = null, delete_reason = null, is_default = true where id = :addr;

-- ================================================================================ the form
create temp table f as select pg_temp.read(:a_reception, format('public.recurring_form(%L)', jsonb_build_object('customer_id', :cust))) as v;
select is(concat_ws(' ', v ->> 'max_months', v ->> 'me', v -> 'start' ->> 'first_on'), concat_ws(' ', 12, :a_reception, :'today'), 'it starts today, with the longest length and the person') from f;
select is(v -> 'addresses' -> 0 ->> 'is_default', 'true', 'the default address first') from f;
select is(jsonb_array_length(v -> 'branches'), 1, 'only locations where the person manages recurring orders') from f;
select ok(jsonb_array_length(v -> 'branches' -> 0 -> 'workspaces') > 0, 'with their workspaces') from f;
select ok(exists (select 1 from f, jsonb_array_elements(v -> 'staff') s where s ->> 'id' = :a_field1), 'anybody of the company may have signed the customer up');
select is(pg_temp.read(:a_field1, format('public.recurring_form(%L)', jsonb_build_object('customer_id', :cust))), null, 'no permission: no form');
select is(pg_temp.read(:a_reception, format('public.recurring_form(%L)', '{"customer_id": "e2d00000-0000-4000-8000-000000000001"}')), null, 'another company''s customer: no form');
select j.id as made from public.jobs j where j.recurring_plan_id = :'active' limit 1 \gset
update public.jobs set requested_on = '2027-01-31' where id = :'made';
select is((select concat_ws(' ', v -> 'start' ->> 'first_on', v -> 'start' ->> 'needs_text', v -> 'start' ->> 'address_id', v -> 'customer' ->> 'id')
           from (select pg_temp.read(:a_reception, format('public.recurring_form(%L)', jsonb_build_object('job_id', :'made'))) as v) x),
  concat_ws(' ', greatest('2027-02-28'::date, :'today'::date), 'Ten boxes of the usual', :addr, :cust), 'from an order: the same things, a month later, never past the 28th');
select is(pg_temp.read(:a_reception, format('public.recurring_form(%L)', jsonb_build_object('plan_id', :'active'))) -> 'plan' ->> 'needs_text', 'Ten boxes of the usual', 'for a change: what the plan says now');
select is(pg_temp.read(:a_reception, format('public.recurring_form(%L)', jsonb_build_object('plan_id', :'no'))), null, 'an ended one is not changed');

-- ============================================================================== calls to make
select id as wait_item from public.follow_up_items where recurring_plan_id = :'waiting' and status = 'open' \gset
create temp table c as select pg_temp.read(:a_reception, 'public.recurring_calls(''{}'')') as v;
select is(v ->> 'total', '2', 'the confirm call and the call-back of the one who declined') from c;
select is(concat_ws(' ', v -> 'rows' -> 0 ->> 'kind', v -> 'rows' -> 0 ->> 'href'), 'recurring_confirm /recurring/calls/' || :'wait_item', 'the oldest first, on its own screen') from c;
select is(split_part(v -> 'rows' -> 1 ->> 'href', '/', 2), 'follow-ups', 'a call-back has the usual call screen') from c;
select is(pg_temp.read(:a_owner, 'public.recurring_calls(''{"mine": true}'')') ->> 'total', '0', 'only mine');
select is(pg_temp.read(:a_field2, 'public.recurring_calls(''{}'')') ->> 'total', '0', 'field staff has none');
select is((select r ->> 'href' from jsonb_array_elements(pg_temp.read(:a_reception, 'public.follow_up_list(''{}'')') -> 'rows') r where r ->> 'id' = :'wait_item'), '/recurring/calls/' || :'wait_item', 'the follow-up list opens the same screen');
create function pg_temp.callpage(p_user uuid, p_item uuid) returns jsonb language sql as $$ select pg_temp.read(p_user, format('public.recurring_call_page(%L)', p_item)) $$;
select is(concat_ws(' ', v ->> 'kind', v -> 'plan' ->> 'needs_text', v -> 'customer' ->> 'mobile', v ->> 'can_open_plan'), 'recurring_confirm Ask about the refill +919700070001 true', 'one call: what to ask and whom') from (select pg_temp.callpage(:a_reception, :'wait_item') as v) x;
select is(pg_temp.callpage(:a_field2, :'wait_item'), null, 'not for somebody who does not have it on a list');
select is(pg_temp.callpage(:b_owner, :'wait_item'), null, 'nor for another company');
update public.follow_up_items set assigned_staff_id = :a_field2 where id = :'wait_item';
select is(concat_ws(' ', v ->> 'can_open_plan', v ->> 'signed_by'), 'false ' || (select full_name from public.staff_profiles where id = :a_reception), 'the person it is given to sees the call, not the plan') from (select pg_temp.callpage(:a_field2, :'wait_item') as v) x;
select is(pg_temp.page(:a_field2, :'waiting'), null, 'really not');
-- Orders switched off for somebody at the location: the call goes with them, unless it is given to them.
create temp table caller as select sp.id from public.staff_profiles sp join public.role_permissions rp on rp.role_id = sp.role_id and rp.permission_key = 'leads.import_assign'
  where sp.tenant_id = :tenant_a and sp.id <> :a_owner and sp.status = 'active'
    and :a_branch_parent in (select sb.branch_id from public.staff_branches sb where sb.staff_id = sp.id) order by sp.id limit 1;
select id as caller from caller \gset
select isnt(pg_temp.callpage(:'caller', :'wait_item'), null, 'who hands out calls opens it');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :'caller', :a_branch_parent, 'jobs');
select is(pg_temp.callpage(:'caller', :'wait_item'), null, 'with Orders off for them there: no call');
select is(jsonb_array_length(jsonb_path_query_array(pg_temp.read(:'caller', 'public.recurring_calls(''{}'')'), format('$.rows[*] ? (@.id == "%s")', :'wait_item')::jsonpath)), 0, 'nor on the list of calls');
select is(pg_temp.act(:'caller', 'call', jsonb_build_object('plan_id', :'waiting', 'item_id', :'wait_item', 'outcome', 'no_answer')), 'plan_not_found', 'nor an answer from them');
select isnt(pg_temp.callpage(:a_field2, :'wait_item'), null, 'the person it is given to keeps it');
delete from public.staff_module_exclusions where staff_id = :'caller' and branch_id = :a_branch_parent and area = 'jobs';

-- =========================================================================== the approval file
\set folder '''d1000000-0000-4000-8000-000000000000/customers/d7000000-0000-4000-8000-000000000001/plans/'''
create function pg_temp.file(p_plan uuid, p_n integer, p_more jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('plan_id', p_plan, 'mime_type', 'application/pdf', 'size_bytes', 2000, 'file_name', 'yes.pdf',
    'storage_path', 'd1000000-0000-4000-8000-000000000000/customers/d7000000-0000-4000-8000-000000000001/plans/' || p_plan || '/0a000000-0000-4000-8000-00000000000' || p_n || '.pdf') || p_more $$;
select is(pg_temp.act(:a_cashier, 'file_add', pg_temp.file(:'active', 1)), 'plan_not_found', 'who may not change the plan adds no file');
select is(pg_temp.act(:a_reception, 'file_add', pg_temp.file(:'active', 1, '{"mime_type": "text/html"}')), 'file_type_invalid', 'a photo or a PDF only');
select is(pg_temp.act(:a_reception, 'file_add', pg_temp.file(:'active', 1, '{"size_bytes": 5242881}')), 'file_too_big', 'up to 5 MB');
select is(pg_temp.act(:a_reception, 'file_add', pg_temp.file(:'active', 1) || jsonb_build_object('storage_path', pg_temp.file(:'stopped', 1) ->> 'storage_path')), 'path_invalid', 'in the folder of this plan');
select is(pg_temp.act(:a_reception, 'file_add', pg_temp.file(:'active', 1)), 'saved', 'the front desk adds one');
select (data ->> 'id')::uuid as file1 from did order by n desc limit 1 \gset
select is(pg_temp.page(:a_reception, :'active') -> 'approval_file', 'null'::jsonb, 'it does not show before it has arrived');
select is(pg_temp.act(:a_reception, 'file_done', jsonb_build_object('plan_id', :'stopped', 'attachment_id', :'file1')), 'file_not_found', 'and belongs to its own plan only');
select is(pg_temp.act(:a_reception, 'file_done', jsonb_build_object('plan_id', :'active', 'attachment_id', :'file1')), 'saved', 'it has arrived');
select is(pg_temp.page(:a_reception, :'active') -> 'approval_file' ->> 'file_name', 'yes.pdf', 'the plan shows it');
create function pg_temp.may_open(p_user uuid, p_path text) returns text language sql as $$ select pg_temp.read(p_user, format('app.can_use_attachment_path(%L)', p_path))::text $$;
select is(pg_temp.may_open(:a_reception, pg_temp.file(:'active', 1) ->> 'storage_path'), 'true', 'and opens it');
select is(pg_temp.may_open(:a_field2, pg_temp.file(:'active', 1) ->> 'storage_path'), 'false', 'field staff does not');
select is(pg_temp.may_open(:b_owner, pg_temp.file(:'active', 1) ->> 'storage_path'), 'false', 'nor another company');
select is(pg_temp.read(:a_field2, format('(select count(*) from public.attachments where id = %L)', :'file1'))::text, '0', 'its record is as private');
select is(pg_temp.read(:a_reception, format('(select count(*) from public.attachments where id = %L)', :'file1'))::text, '1', 'and read by those who see the plan');
select pg_temp.act(:a_reception, 'file_add', pg_temp.file(:'active', 2));
select (data ->> 'id')::uuid as file2 from did order by n desc limit 1 \gset
select is(pg_temp.act(:a_reception, 'file_done', jsonb_build_object('plan_id', :'active', 'attachment_id', :'file2')), 'saved', 'a newer one');
select is((select concat_ws(' ', a.deleted_at is not null, p.approval_attachment_id) from public.attachments a, public.recurring_plans p where a.id = :'file1' and p.id = :'active'), 't ' || :'file2', 'takes its place');
select is((select count(*)::int from public.recycle_bin where record_id = :'file1'), 0, 'and the old one is not brought back');
select is(pg_temp.act(:a_reception, 'file_remove', jsonb_build_object('plan_id', :'active', 'attachment_id', :'file2')), 'reason_required', 'taking it off needs a reason');
select is(pg_temp.act(:a_reception, 'file_remove', jsonb_build_object('plan_id', :'active', 'attachment_id', :'file2', 'reason', 'Wrong paper')), 'saved', 'with one it goes');
select is(pg_temp.page(:a_reception, :'active') -> 'approval_file', 'null'::jsonb, 'from the page too');
-- The clean-up rule: only once the plan has ended that long ago.
update public.attachments set created_at = now() - interval '13 months' where id in (:'file1', :'file2');
select is(app.retention_erase_photos(:tenant_a, now() - interval '12 months'), 0, 'the plan runs: its files stay');
select pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'stopped', 'reason', 'Moved away'));
insert into public.attachments (tenant_id, customer_id, recurring_plan_id, purpose, storage_path, file_name, mime_type, size_bytes, created_at)
values (:tenant_a, :cust, :'stopped', 'plan_approval', pg_temp.file(:'stopped', 3) ->> 'storage_path', 'old.pdf', 'application/pdf', 10, now() - interval '13 months');
select is(app.retention_erase_photos(:tenant_a, now() - interval '12 months'), 0, 'ended today: not yet');
select is(app.retention_counts(:tenant_a, 12::smallint, 30::smallint, now() + interval '13 months') ->> 'photos', app.retention_erase_photos(:tenant_a, now() + interval '1 month')::text, 'the number the settings page names is the number that goes');
select is((select concat_ws(' ', a.erased_at is not null, a.file_name) from public.attachments a where a.recurring_plan_id = :'stopped'), 't', 'a year after the end it is cleared');

-- ================================================================================ the messages
select is((select count(*)::int from public.workspaces w where not exists (select 1 from public.message_templates m where m.workspace_id = w.id and m.when_used = 'plan_confirmed')
             or not exists (select 1 from public.message_templates m where m.workspace_id = w.id and m.when_used = 'plan_ended')), 0, 'every workspace has both examples');
select throws_ok($$insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text) select tenant_id, id, 'Bad', 'plan_ended', 'About {job number}' from public.workspaces limit 1$$, '23514', null, 'a plan message knows no order number');
select throws_ok($$insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text) select tenant_id, id, 'Bad', 'job_received', 'Until {end date}' from public.workspaces limit 1$$, '23514', null, 'and an order message no end date');
select is(pg_temp.act(:a_cashier, 'message', jsonb_build_object('plan_id', :'active', 'event', 'plan_confirmed')), 'plan_not_found', 'not for somebody who only looks');
select is(pg_temp.act(:a_reception, 'message', jsonb_build_object('plan_id', :'active', 'event', 'plan_ended')), 'message_not_now', 'not the wrong message');
select is(pg_temp.act(:a_reception, 'message', jsonb_build_object('plan_id', :'active', 'event', 'plan_confirmed')), 'saved', 'the front desk opens the message');
select is((select data ->> 'number' from did order by n desc limit 1), '919700070001', 'to the customer');
select ok((select data ->> 'text' like 'Hello Plan customer one, your recurring order with % is confirmed: every month on day 5. The next one is on %' and data ->> 'text' !~ '[{}]' from did order by n desc limit 1), 'with this plan''s details filled in');
select is((select details ->> 'event' from public.recurring_plan_changes where plan_id = :'active' and change_kind = 'message_sent'), 'plan_confirmed', 'and it is in the history');
select ok(exists (select 1 from app.run_recurring_orders((((select ends_on from public.recurring_plans where id = :'short') + 1) + time '23:00') at time zone 'Asia/Kolkata', '1 minute')), 'time passes');
select is(pg_temp.plan_says(:'short'), 'expired next -', 'a plan has ended');
select id as end_item from public.follow_up_items where recurring_plan_id = :'short' and kind = 'plan_expired_message' \gset
select is(pg_temp.act(:a_field2, 'message', jsonb_build_object('item_id', :'end_item', 'event', 'plan_ended')), 'plan_not_found', 'its message is the desk''s');
select is(pg_temp.act(:a_cashier, 'message', jsonb_build_object('item_id', :'end_item', 'event', 'plan_ended')), 'saved', 'whoever works the follow-up list sends it with one tap');
select is((select concat_ws(' ', status, outcome) from public.follow_up_items where id = :'end_item'), 'done sent', 'which takes it off the list');
insert into public.flag_types (id, tenant_id, name, stops_contact) values ('d7f00000-0000-4000-8000-000000000001', :tenant_a, 'No calls please', true);
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, :cust, 'd7f00000-0000-4000-8000-000000000001', :a_owner);
select is(pg_temp.act(:a_reception, 'message', jsonb_build_object('plan_id', :'short', 'event', 'plan_ended')), 'no_contact', 'never to a customer who asked not to be contacted');
update public.customer_flags set removed_at = now(), removed_by = :a_owner, remove_reason = 'Asked again' where customer_id = :cust;

-- ============================================================================ the reminder call
select pg_temp.confirmed('{"plan_type": "reminder", "address_id": null, "customer_id": "d7000000-0000-4000-8000-000000000002"}') as rem \gset
update public.recurring_plans set unreachable_in_row = 2 where id = :'rem';
insert into public.follow_up_items (id, tenant_id, branch_id, kind, customer_id, recurring_plan_id, due_at, dedupe_key, assigned_staff_id)
values ('d7f10000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, 'reminder_plan_call', :cust2, :'rem', now(), :'rem' || ':' || :'fifth', :a_reception);
select is((select pg_temp.callpage(:a_reception, 'd7f10000-0000-4000-8000-000000000001') ->> 'for_on'), :'fifth', 'the reminder call says which date it is about');
select is((select r ->> 'for_on' from jsonb_array_elements(pg_temp.read(:a_reception, 'public.recurring_calls(''{}'')') -> 'rows') r where r ->> 'id' = 'd7f10000-0000-4000-8000-000000000001'), :'fifth', 'on the list too');
insert into public.recurring_plan_dates (tenant_id, plan_id, original_on, state, new_on, reason, created_by)
  values (:tenant_a, :'rem', :'fifth', 'moved', :'fifth'::date + 3, 'Test', :a_reception);
select is((select pg_temp.callpage(:a_reception, 'd7f10000-0000-4000-8000-000000000001') ->> 'for_on')::date, :'fifth'::date + 3, 'the day it was moved to');
select is((select pg_temp.callpage(:a_reception, 'd7f10000-0000-4000-8000-000000000001') -> 'plan' ->> 'unreachable_in_row'), '2', 'the reminder call shows the calls nobody answered');
create function pg_temp.lead(p_user uuid, p_action text, p jsonb) returns text language plpgsql as $$
declare v_hint text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform public.keyed_action('leads_action', v_session, '198.51.100.72', p_action, p, gen_random_uuid()::text);
  perform set_config('request.jwt.claims', '', true);
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
select is(pg_temp.lead(:a_reception, 'item_call', '{"item_id": "d7f10000-0000-4000-8000-000000000001", "outcome": "no_answer", "request_key": "d7f20000-0000-4000-8000-000000000001"}'), 'item_kind_invalid', 'the other call screen does not take it');
-- "Yes, make the order now": a typed order; the call on the recurring order leads to it.
set local session_replication_role = replica;
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by)
select 'd7f30000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, r.workspace_id, 'PD-977001', r.customer_id, 'phone', :'today', 'Typed', s.id, :a_reception, :a_reception
from public.recurring_plans r join public.workspace_stages s on s.workspace_id = r.workspace_id and s.tag = 'new' where r.id = :'rem' limit 1;
set local session_replication_role = origin;
select is(pg_temp.lead(:a_reception, 'convert_item', '{"item_id": "d7f10000-0000-4000-8000-000000000001", "job_id": "d7f30000-0000-4000-8000-000000000001", "request_key": "d7f20000-0000-4000-8000-000000000002"}'), 'saved', 'the order is made from the call');
select is((select concat_ws(' ', c ->> 'call_purpose', c ->> 'outcome', c ->> 'for_on', c -> 'made_order' ->> 'job_number') from jsonb_array_elements(pg_temp.page(:a_reception, :'rem') -> 'calls') c where c ->> 'call_purpose' = 'reminder'),
  'reminder confirmed ' || (:'fifth'::date + 3) || ' PD-977001', 'the page of the recurring order shows the call, its date and the order');
select is((select unreachable_in_row::int from public.recurring_plans where id = :'rem'), 0, 'somebody answered');

-- ================================================================ reports, dashboard, briefing
create temp table rp as select pg_temp.read(:a_owner, 'public.report_run(''recurring'', ''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'')') as v;
select is((select sum((r ->> 1)::int)::int from rp, jsonb_array_elements(v -> 'rows') r), (select count(*)::int from public.recurring_plans where branch_id = :a_branch_parent), 'the report counts every plan once');
select is((select (v ->> 'count')::int from (select pg_temp.read(:a_owner, 'public.report_run(''recurring_list'', ''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'')') as v) x), (select count(*)::int from public.recurring_plans where branch_id = :a_branch_parent), 'and the list names each');
select is(pg_temp.read(:a_reception, 'public.report_run(''recurring'', ''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'')'), null, 'only for those who may see reports');
select is((select g -> 'recurring' from jsonb_array_elements(pg_temp.read(:a_owner, format('public.dashboard_more(%L, %L, %L)', :'today', :'today', :a_branch_parent)) -> 'groups') g limit 1),
  (select jsonb_build_object('active', count(*) filter (where status = 'active'), 'paused', count(*) filter (where status = 'paused'), 'waiting', count(*) filter (where status = 'awaiting_confirmation'),
     'ending', count(*) filter (where status = 'active' and ends_on <= :'today'::date + 30)) from public.recurring_plans where branch_id = :a_branch_parent), 'the dashboard line');
select is((select b ->> 'plans_ending' from jsonb_array_elements(pg_temp.read(:a_owner, 'public.morning_briefing()') -> 'branches') b where b ->> 'id' = :a_branch_parent), '0', 'the briefing: none ends this week');
update public.recurring_plans set ends_on = greatest(:'today'::date + 7, first_on) where id = :'waiting' and first_on <= :'today'::date + 7;
select is((select b ->> 'plans_ending' from jsonb_array_elements(pg_temp.read(:a_owner, 'public.morning_briefing()') -> 'branches') b where b ->> 'id' = :a_branch_parent),
  (select count(*)::text from public.recurring_plans where branch_id = :a_branch_parent and status in ('awaiting_confirmation', 'active', 'paused') and ends_on <= :'today'::date + 7), 'one that does is named');

-- ======================================================================== the longest time
select is(pg_temp.act(:a_reception, 'set_max_months', '{"months": 6}'), 'not_allowed', 'only the Owner sets the longest time');
select is(pg_temp.act(:a_owner, 'set_max_months', '{"months": 61}'), 'months_invalid', 'at most 60 months');
select is(pg_temp.act(:a_owner, 'set_max_months', '{}'), 'months_invalid', 'and never nothing');
select is(pg_temp.act(:a_owner, 'set_max_months', '{"months": 6}'), 'saved', 'the Owner sets 6 months');
select is(pg_temp.read(:a_owner, format('public.recurring_form(%L)', jsonb_build_object('customer_id', :cust))) ->> 'max_months', '6', 'and the form offers it');
select is((select recurring_max_months::int from public.tenant_settings where tenant_id <> :tenant_a order by tenant_id limit 1), 12, 'another company keeps its own');

-- ==================================================================================== switched off
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_a, 'recurring_orders', 'off', 'Test') on conflict (tenant_id, module_key) do update set override_state = 'off';
select is(app.module_on(:tenant_a, 'recurring_orders'), false, 'the company switched recurring orders off');
select is(pg_temp.list(:a_owner), null, 'no list');
select is(pg_temp.page(:a_owner, :'active'), null, 'no page');
select is(pg_temp.read(:a_owner, 'public.recurring_calls(''{}'')'), null, 'no calls');
select is(pg_temp.callpage(:a_owner, :'wait_item'), null, 'no call');
select is(pg_temp.read(:a_owner, format('public.recurring_form(%L)', jsonb_build_object('customer_id', :cust))), null, 'no form');
select is(pg_temp.act(:a_reception, 'message', jsonb_build_object('plan_id', :'active', 'event', 'plan_confirmed')), 'module_off', 'no message');
select is(pg_temp.read(:a_owner, 'public.report_run(''recurring'', ''{}'')'), null, 'no report');
select ok(not (pg_temp.read(:a_owner, format('public.dashboard_more(%L, %L, %L)', :'today', :'today', :a_branch_parent)) -> 'groups' -> 0) ? 'recurring', 'no line on the dashboard');
select is((select count(*)::int > 3 from public.recurring_plans where tenant_id = :tenant_a), true, 'the history itself stays');

-- ================================================================================ a removed company
-- The plan names its approval file and the file names its plan: neither may hold the other back.
update public.recurring_plans set approval_attachment_id = :'file2' where id = :'active';
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_a), 'a company with an approval file can be removed');

select * from finish();
rollback;
