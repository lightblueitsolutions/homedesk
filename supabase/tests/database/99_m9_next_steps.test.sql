-- M9, the next-step helper (docs/next-steps.md; DL-6340 to DL-6357): which suggestion shows on an order or an
-- ended recurring order, to whom, what an answer does, and who writes the rules.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
\ir _m9_make.psql
select no_plan();
update public.next_step_rules set is_active = false;
\set parent '''d1b00000-0000-4000-8000-000000000001'''
create function pg_temp.shown(p_user uuid, p_job text) returns jsonb language sql as $$
  select pg_temp.read_as(p_user, format('select public.next_steps(jsonb_build_object(''job_id'', %L))', pg_temp.job(p_job))) $$;
create function pg_temp.steps(p_user uuid, p_job text) returns text language sql as $$
  select coalesce(string_agg(s ->> 'text', ', ' order by n), '') from jsonb_array_elements(pg_temp.shown(p_user, p_job) -> 'steps') with ordinality x(s, n) $$;
create function pg_temp.step(p_text text) returns uuid language sql as $$ select id from public.next_step_rules where suggestion_text = p_text and tenant_id = 'd1000000-0000-4000-8000-000000000000' $$;
create function pg_temp.save(p_user uuid, p_more jsonb) returns text language sql as $$
  select pg_temp.act(p_user, 'save_rule', jsonb_build_object('name', 'A rule', 'workspace_id', 'd1a00000-0000-4000-8000-000000000001', 'shown_after', 'job_completed',
    'suggestion_text', 'Offer a monthly order', 'action', 'none', 'only_without_plan', true, 'is_active', true) || p_more, 'next_step_action') $$;
-- As if every rule had been written a month ago; then, if asked, only one of them is in use.
create function pg_temp.aged(p_only text default null) returns void language plpgsql as $$
begin
  set constraints all immediate;
  alter table public.next_step_rules disable trigger user;
  update public.next_step_rules set created_at = now() - interval '30 days', shown_from = now() - interval '30 days', is_active = case when p_only is null then is_active else suggestion_text = p_only end;
  alter table public.next_step_rules enable trigger user;
end $$;
create function pg_temp.answer(p_user uuid, p_job text, p_rule text, p_answer text, p_more jsonb default '{}') returns text language sql as $$
  select pg_temp.act(p_user, 'answer', jsonb_build_object('job_id', pg_temp.job(p_job), 'rule_id', pg_temp.step(p_rule), 'answer', p_answer) || p_more, 'next_step_action') $$;
select pg_temp.cust(n) from unnest(array['Score customer', 'Next one', 'Next two', 'Next three', 'Next four', 'Flagged']) n \g /dev/null

-- ---------------------------------------------------------------- 1. the rules: the Owner writes them
select is(pg_temp.save(:a_manager, '{}'), 'not_allowed', 'a manager does not write rules');
select is(pg_temp.save(:a_owner, '{"name": "x"}'), 'name_invalid', 'a name of two letters or more');
select is(pg_temp.save(:a_owner, '{"suggestion_text": " "}'), 'text_invalid', 'a text');
select is(pg_temp.save(:a_owner, '{"shown_after": "never"}'), 'value_invalid', 'a moment that exists');
select is(pg_temp.save(:a_owner, '{"action": "delete_all"}'), 'value_invalid', 'an action that exists');
select is(pg_temp.save(:a_owner, jsonb_build_object('workspace_id', :ws_b)), 'workspace_invalid', 'not a workspace of another company');
select is(pg_temp.save(:a_owner, '{"action": "new_first_entry"}'), 'action_workspace_invalid', 'a new order needs its workspace');
select is(pg_temp.save(:a_owner, jsonb_build_object('action', 'new_first_entry', 'action_workspace_id', :ws_b)), 'action_workspace_invalid', 'of the own company');
insert into public.message_templates (id, tenant_id, workspace_id, name, message_text, when_used) values
  ('d9e00000-0000-4000-8000-000000000001', :tenant_a, :ws_pd, 'Monthly offer', 'Shall we bring this every month?', 'custom'),
  ('d9e00000-0000-4000-8000-000000000002', :tenant_a, :ws_ls, 'Other workspace', 'Hello', 'custom');
select is(pg_temp.save(:a_owner, '{"action": "send_template"}'), 'action_template_invalid', 'a message needs its text');
select is(pg_temp.save(:a_owner, '{"action": "send_template", "action_template_id": "d9e00000-0000-4000-8000-000000000002"}'), 'action_template_invalid', 'of the same workspace');
select is(pg_temp.save(:a_owner, '{"action": "send_template", "action_template_id": "d9e00000-0000-4000-8000-000000000001", "shown_after": "plan_expired"}'), 'action_not_there', 'an ended recurring order has its own ready messages');
select is(pg_temp.save(:a_owner, '{}'), 'ok', 'saved');
select is((select created_by from public.next_step_rules where id = pg_temp.step('Offer a monthly order')), :a_owner::uuid, 'with who wrote it');
select is(pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer a monthly order'), 'suggestion_text', 'Offer it every month')), 'ok', 'changed');
select is((select count(*) from public.next_step_rules where tenant_id = :tenant_a and is_active), 1::bigint, 'the same rule, not a second one');
select is(pg_temp.save(:b_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'workspace_id', :ws_b)), 'rule_not_found', 'another company cannot touch it');
select is(pg_temp.act(:a_manager, 'save_compulsory', jsonb_build_object('workspace_id', :ws_pd, 'on', true), 'next_step_action'), 'not_allowed', 'nor make an answer needed');

-- ---------------------------------------------------------------- 2. which one shows, and to whom
select pg_temp.mkjob('NX-000001', :a_branch_parent, pg_temp.cid('Next one'), 1, 'completed') \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000001'), '', 'an order finished before the rule was written is left alone');
set constraints all immediate;
alter table public.next_step_rules disable trigger user;
update public.next_step_rules set created_at = now() - interval '30 days', shown_from = now() - interval '30 days';
alter table public.next_step_rules enable trigger user;
select is(pg_temp.steps(:a_reception, 'NX-000001'), 'Offer it every month', 'the desk reads the suggestion on a finished order');
select is(pg_temp.shown(:a_reception, 'NX-000001') #>> '{steps,0,must_answer}', 'false', 'and may close it');
select is(pg_temp.shown(:b_owner, 'NX-000001'), null, 'nor another company');
select is(pg_temp.shown(:a_field2, 'NX-000001'), null, 'nor a field person who did not do it');
select pg_temp.mkjob('NX-000002', :a_branch_parent, pg_temp.cid('Next one'), 9, 'completed') \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000002'), '', 'after seven days it is over');
select pg_temp.mkjob('NX-000003', :a_branch_parent, pg_temp.cid('Next one'), 0, 'cancelled') \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000003'), '', 'not on a cancelled order');
select pg_temp.save(:a_owner, '{"suggestion_text": "Ask for a second item", "shown_after": "first_entry_saved"}') \g /dev/null
select pg_temp.mkjob('NX-000004', :a_branch_parent, pg_temp.cid('Next two'), 0, 'new') \g /dev/null
alter table public.next_step_rules disable trigger user;
update public.next_step_rules set created_at = now() - interval '30 days', shown_from = now() - interval '30 days';
alter table public.next_step_rules enable trigger user;
select is(pg_temp.steps(:a_reception, 'NX-000004'), 'Ask for a second item', 'after a first entry');
select is(pg_temp.steps(:a_reception, 'NX-000001'), 'Offer it every month', 'which is over once the order is finished');
-- a rating: only for people who may see ratings, and only a good one
select pg_temp.save(:a_owner, '{"suggestion_text": "Ask for a friend", "shown_after": "rating_received"}') \g /dev/null
alter table public.next_step_rules disable trigger user;
update public.next_step_rules set created_at = now() - interval '30 days', shown_from = now() - interval '30 days', is_active = shown_after = 'rating_received' where tenant_id = :tenant_a;
alter table public.next_step_rules enable trigger user;
select is(pg_temp.steps(:a_owner, 'NX-000001'), '', 'no rating yet');
select pg_temp.rate(pg_temp.job('NX-000001'), 5, null, 0) \g /dev/null
select is(pg_temp.steps(:a_owner, 'NX-000001'), 'Ask for a friend', 'after a good rating');
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
select is(pg_temp.steps(:a_reception, 'NX-000001'), '', 'who may not see ratings does not learn of one');
select pg_temp.mkjob('NX-000005', :a_branch_parent, pg_temp.cid('Next three'), 0, 'completed') \g /dev/null
select pg_temp.rate(pg_temp.job('NX-000005'), 3, null, 0) \g /dev/null
select is(pg_temp.steps(:a_owner, 'NX-000005'), '', 'after a poor rating nothing is offered');
alter table public.next_step_rules disable trigger user;
update public.next_step_rules set is_active = shown_after = 'job_completed' and suggestion_text = 'Offer it every month' where tenant_id = :tenant_a;
alter table public.next_step_rules enable trigger user;

-- a running recurring order in the same workspace
insert into public.recurring_plans (id, tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, needs_text, status, created_by, signed_by_staff_id)
select 'd9a00000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, :ws_pd, pg_temp.cid('Next one'), 'reminder', 1, 'week', :today, :today + 100, 'x', 'awaiting_confirmation', :a_reception, :a_reception;
select is(pg_temp.steps(:a_reception, 'NX-000001'), '', 'not while the customer has a recurring order there');
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'only_without_plan', false)) \g /dev/null
select pg_temp.aged() \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000001'), 'Offer it every month', 'unless the rule says otherwise');

-- ---------------------------------------------------------------- 3. answers
select is(pg_temp.answer(:a_field2, 'NX-000001', 'Offer it every month', 'not_now'), 'not_there', 'who does not see it does not answer it');
select is(pg_temp.answer(:b_owner, 'NX-000001', 'Offer it every month', 'not_now'), 'not_there', 'nor another company');
select is(pg_temp.answer(:a_reception, 'NX-000001', 'Offer it every month', 'maybe'), 'value_invalid', 'done, not now or declined');
select is(pg_temp.answer(:a_reception, 'NX-000001', 'Offer it every month', 'customer_declined'), 'reason_needed', 'declined needs a reason');
select is(pg_temp.answer(:a_reception, 'NX-000001', 'Offer it every month', 'customer_declined', '{"declined_reason": "other"}'), 'reason_text_needed', 'and another reason its words');
select is(pg_temp.answer(:a_reception, 'NX-000001', 'Offer it every month', 'not_now'), 'ok', 'not now is an answer');
select is(pg_temp.steps(:a_reception, 'NX-000001'), '', 'and it does not come back for this order');
select is((select row(answer, branch_id, customer_id = pg_temp.cid('Next one'), created_by, action)::text from public.next_step_answers where job_id = pg_temp.job('NX-000001')),
  row('not_now', :parent::uuid, true, :a_reception::uuid, 'none')::text, 'it stands with who gave it');
select is(pg_temp.answer(:a_reception, 'NX-000001', 'Offer it every month', 'done'), 'ok', 'a second person at the same moment is not told off');
select is((select count(*) from public.next_step_answers where job_id = pg_temp.job('NX-000001')), 1::bigint, 'but the first answer stays the only one');
select throws_ok($$ delete from public.next_step_answers $$, '42501', null, 'answers are never deleted');

-- compulsory
select is(pg_temp.act(:a_owner, 'save_compulsory', jsonb_build_object('workspace_id', :ws_pd, 'on', true), 'next_step_action'), 'ok', 'the Owner asks for an answer');
select pg_temp.did('NX-000006', :a_branch_parent, 0, :a_reception, :a_field1) \g /dev/null
select is(pg_temp.shown(:a_reception, 'NX-000006') #>> '{steps,0,must_answer}', 'true', 'the desk has to answer');
select is(pg_temp.steps(:a_field1, 'NX-000006'), 'Offer it every month', 'the field person who did it reads it too');
select is(pg_temp.shown(:a_field1, 'NX-000006') #>> '{steps,0,must_answer}', 'false', 'and never has to answer, at the door');
select is(pg_temp.answer(:a_field1, 'NX-000006', 'Offer it every month', 'customer_declined', '{"declined_reason": "price"}'), 'ok', 'but may');

-- a recurring order: declined joins the list, and the module and the flag count
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'action', 'create_recurring_plan')) \g /dev/null
select pg_temp.aged() \g /dev/null
select pg_temp.mkjob('NX-000007', :a_branch_parent, pg_temp.cid('Next two'), 0, 'completed') \g /dev/null
select is((pg_temp.shown(:a_reception, 'NX-000007') #>> '{steps,0,can_act}')::boolean, (select :parent::uuid = any (x) from (select (pg_temp.read_as(:a_reception, 'select to_jsonb(app.branch_ids_with(''jobs.manage_recurring''))'))) q(j), lateral (select array(select jsonb_array_elements_text(j)::uuid) as x) y), 'the button shows for who may make recurring orders');
-- who can't make one leaves it to the office
select pg_temp.did('NX-000012', :a_branch_parent, 0, :a_reception, :a_field1) \g /dev/null
select is(pg_temp.shown(:a_field1, 'NX-000012') #>> '{steps,0,can_act}', 'false', 'a field person can not make one');
select is(pg_temp.answer(:a_field1, 'NX-000012', 'Offer it every month', 'done'), 'not_allowed', 'so does not call it done');
select is(pg_temp.answer(:a_field1, 'NX-000012', 'Offer it every month', 'not_now'), 'not_allowed', 'nor puts it away for the office');
select is(pg_temp.steps(:a_reception, 'NX-000012'), 'Offer it every month', 'it waits for the desk');
create temp table dl as select pg_temp.read_as(:a_reception, 'select public.next_step_declined(''{}'')') as v;
select is((select (v ->> 'total')::int from dl), 0, 'a decline of something else is not on the list of recurring orders');
select is(pg_temp.answer(:a_reception, 'NX-000007', 'Offer it every month', 'customer_declined', jsonb_build_object('declined_reason', 'other', 'reason_text', 'Buys elsewhere', 'call_back_on', pg_temp.d(-5))), 'ok', 'declined, with a day to call back');
create or replace temp view dv as select pg_temp.read_as(:a_reception, 'select public.next_step_declined(''{}'')') as v;
select is((select string_agg(concat_ws(' ', r ->> 'customer_name', r ->> 'declined_reason', r ->> 'reason_text', r ->> 'call_back_on'), ', ') from dv, jsonb_array_elements(v -> 'rows') r), 'Next two other Buys elsewhere ' || pg_temp.d(-5), 'on the declined list');
select is((select row(f.kind, f.status, (f.due_at at time zone 'Asia/Kolkata')::text, f.workspace_id)::text from public.follow_up_items f where f.customer_id = pg_temp.cid('Next two') and f.kind = 'next_step_call'),
  row('next_step_call', 'open', (pg_temp.d(-5) + time '09:00')::text, :ws_pd::uuid)::text, 'and a call on that morning');
select is(pg_temp.read_as(:b_owner, 'select public.next_step_declined(''{}'')') ->> 'total', '0', 'another company sees none');
insert into public.recurring_plans (id, tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, needs_text, status, created_by, signed_by_staff_id)
select 'd9a00000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, :ws_pd, pg_temp.cid('Next two'), 'reminder', 1, 'week', :today, :today + 100, 'x', 'awaiting_confirmation', :a_reception, :a_reception;
select is((select (v ->> 'total')::int from dv), 0, 'who starts one after all leaves the list');
select pg_temp.mkjob('NX-000008', :a_branch_parent, pg_temp.cid('Flagged'), 0, 'completed') \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000008'), 'Offer it every month', 'offered');
insert into public.flag_types (id, tenant_id, name, tone, stops_contact) values ('d9f00000-0000-4000-8000-000000000001', :tenant_a, 'Asked not to be called', 'danger', true);
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, pg_temp.cid('Flagged'), 'd9f00000-0000-4000-8000-000000000001', :a_reception);
select is(pg_temp.steps(:a_reception, 'NX-000008'), '', 'not to a customer with "do not contact"');

-- a follow-up call, made with the answer
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'action', 'add_follow_up_call')) \g /dev/null
select pg_temp.aged() \g /dev/null
select pg_temp.mkjob('NX-000009', :a_branch_parent, pg_temp.cid('Next three'), 0, 'completed') \g /dev/null
select is(pg_temp.answer(:a_reception, 'NX-000009', 'Offer it every month', 'done'), 'day_needed', 'a call needs a day');
select is(pg_temp.answer(:a_reception, 'NX-000009', 'Offer it every month', 'done', jsonb_build_object('call_on', pg_temp.d(1))), 'day_invalid', 'today or later');
select is(pg_temp.answer(:a_reception, 'NX-000009', 'Offer it every month', 'done', jsonb_build_object('call_on', pg_temp.d(0))), 'ok', 'today');
select is((select row(count(*), min(note), min(job_id::text) = pg_temp.job('NX-000009')::text)::text from public.follow_up_items where customer_id = pg_temp.cid('Next three') and kind = 'next_step_call'), '(1,"Offer it every month",t)', 'one call, with what to say and the order');
select ok((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_reception, 'select public.follow_up_list(''{}'')') -> 'rows') r where r ->> 'kind' = 'next_step_call') >= 1
  or (pg_temp.read_as(:a_reception, 'select public.follow_up_list(''{}'')'))::text like '%next_step_call%', 'it stands on the Follow-up list');

-- a message, and a new order elsewhere
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'action', 'send_template', 'action_template_id', 'd9e00000-0000-4000-8000-000000000001')) \g /dev/null
select pg_temp.aged() \g /dev/null
select pg_temp.mkjob('NX-000010', :a_branch_parent, pg_temp.cid('Next four'), 0, 'completed') \g /dev/null
select is(pg_temp.shown(:a_owner, 'NX-000010') #>> '{steps,0,template_id}', 'd9e00000-0000-4000-8000-000000000001', 'the message to send');
update public.message_templates set is_active = false where id = 'd9e00000-0000-4000-8000-000000000001';
select is(pg_temp.steps(:a_owner, 'NX-000010'), '', 'not when that message is switched off');
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'action', 'new_first_entry', 'action_workspace_id', :ws_ls)) \g /dev/null
select pg_temp.aged() \g /dev/null
select is(pg_temp.shown(:a_owner, 'NX-000010') #>> '{steps,0,action_workspace_id}', 'd1a00000-0000-4000-8000-000000000002', 'the workspace of the new order');
select is(pg_temp.answer(:a_reception, 'NX-000010', 'Offer it every month', 'customer_declined', '{"declined_reason": "price"}'), 'ok', 'declined there');
select is((select workspace_id from public.next_step_answers where job_id = pg_temp.job('NX-000010')), :ws_ls::uuid, 'the workspace that was offered stands with it');

-- ---------------------------------------------------------------- 4. an ended recurring order
select pg_temp.save(:a_owner, '{"suggestion_text": "Offer to go on", "shown_after": "plan_expired", "action": "create_recurring_plan"}') \g /dev/null
alter table public.next_step_rules disable trigger user;
update public.next_step_rules set created_at = now() - interval '30 days', shown_from = now() - interval '30 days';
alter table public.next_step_rules enable trigger user;
set constraints all immediate;
alter table public.recurring_plans disable trigger user;
create temp view ended as select pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', 'select public.next_steps(''{"plan_id": "d9a00000-0000-4000-8000-000000000001"}'')') as v;
select is((select v from ended), null, 'nothing while it runs');
update public.recurring_plans set status = 'expired', ended_at = now(), next_on = null where id = 'd9a00000-0000-4000-8000-000000000001';
alter table public.recurring_plans enable trigger user;
select is((select v #>> '{steps,0,text}' from ended), 'Offer to go on', 'when it has ended');
select is(pg_temp.act(:a_reception, 'answer', jsonb_build_object('plan_id', 'd9a00000-0000-4000-8000-000000000001', 'rule_id', pg_temp.step('Offer to go on'), 'answer', 'not_now'), 'next_step_action'), 'ok', 'answered');
select is((select v from ended), null, 'once');

-- ---------------------------------------------------------------- 5. done by the form
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Offer it every month'), 'suggestion_text', 'Offer it every month', 'action', 'create_recurring_plan')) \g /dev/null
select pg_temp.aged() \g /dev/null
select pg_temp.mkjob('NX-000011', :a_branch_parent, pg_temp.cid('Next four'), 0, 'completed') \g /dev/null
insert into public.recurring_plans (id, tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, needs_text, status, created_by, signed_by_staff_id)
select 'd9a00000-0000-4000-8000-000000000003', :tenant_a, :a_branch_parent, :ws_pd, pg_temp.cid('Next four'), 'reminder', 1, 'week', :today, :today + 100, 'x', 'awaiting_confirmation', :a_reception, :a_reception;
select is(pg_temp.answer(:a_reception, 'NX-000011', 'Offer it every month', 'done', '{"made_plan_id": "d9a00000-0000-4000-8000-000000000002"}'), 'value_invalid', 'not with the recurring order of another customer');
select is(pg_temp.answer(:a_reception, 'NX-000011', 'Offer it every month', 'done', '{"made_plan_id": "d9a00000-0000-4000-8000-000000000003"}'), 'ok', 'done, also though the customer has one now: it is the one just made');
select is((select made_plan_id::text from public.next_step_answers where job_id = pg_temp.job('NX-000011')), 'd9a00000-0000-4000-8000-000000000003', 'and the answer names it');

-- ---------------------------------------------------------------- 6. closed doors
select ok(not has_function_privilege('authenticated', 'public.next_step_action(uuid, inet, text, jsonb)', 'execute'), 'saves go through the server');
select ok(not has_function_privilege('anon', 'public.next_steps(jsonb)', 'execute') and not has_function_privilege('anon', 'public.next_step_declined(jsonb)', 'execute'), 'nothing before sign-in');
select is(pg_temp.act(:a_owner, 'remove_rule', '{}', 'next_step_action'), 'value_invalid', 'no other action');

-- ---------------------------------------------------------------- 7. found by the review of 26 December
create function pg_temp.plan(p_id text, p_customer text, p_branch uuid, p_workspace uuid, p_by uuid) returns void language sql as $$
  insert into public.recurring_plans (id, tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_every, repeat_unit, first_on, ends_on, needs_text, status, created_by, signed_by_staff_id)
  select ('d9a00000-0000-4000-8000-0000000000' || p_id)::uuid, 'd1000000-0000-4000-8000-000000000000', p_branch, p_workspace, pg_temp.cid(p_customer), 'reminder', 1, 'week', d, d + 100, 'x', 'awaiting_confirmation', p_by, p_by
  from (select app.tenant_today('d1000000-0000-4000-8000-000000000000')) q(d) $$;
select pg_temp.cust(n) from unnest(array['R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7', 'R8', 'R9']) n \g /dev/null
update public.message_templates set is_active = true where id = 'd9e00000-0000-4000-8000-000000000001';
select pg_temp.act(:a_owner, 'save_compulsory', jsonb_build_object('workspace_id', :ws_pd, 'on', true), 'next_step_action') \g /dev/null
select pg_temp.save(:a_owner, '{"suggestion_text": "Text only"}') \g /dev/null
select pg_temp.save(:a_owner, '{"suggestion_text": "Plan", "action": "create_recurring_plan"}') \g /dev/null
select pg_temp.save(:a_owner, '{"suggestion_text": "After stars", "shown_after": "rating_received", "action": "add_follow_up_call"}') \g /dev/null
select pg_temp.save(:a_owner, '{"suggestion_text": "Message", "action": "send_template", "action_template_id": "d9e00000-0000-4000-8000-000000000001"}') \g /dev/null
select pg_temp.save(:a_owner, jsonb_build_object('suggestion_text', 'Elsewhere', 'action', 'new_first_entry', 'action_workspace_id', :ws_ls)) \g /dev/null

-- a customer's own words: never in the activity log, and gone when the customer's details are removed
select pg_temp.aged('Plan') \g /dev/null
select pg_temp.mkjob('NX-000020', :a_branch_parent, pg_temp.cid('R1'), 0, 'completed') \g /dev/null
select pg_temp.mkjob('NX-000021', :a_branch_parent, pg_temp.cid('R2'), 0, 'completed') \g /dev/null
select pg_temp.answer(:a_reception, 'NX-000020', 'Plan', 'customer_declined', '{"declined_reason": "other", "reason_text": "Private words one"}') \g /dev/null
select pg_temp.answer(:a_reception, 'NX-000021', 'Plan', 'customer_declined', '{"declined_reason": "price", "reason_text": "Private words two"}') \g /dev/null
select is((select count(*) from public.activity_log where new_values::text like '%Private words%'), 0::bigint, 'what a customer said is not copied into the activity log');
select isnt((select count(*) from public.activity_log where action like 'jobs.next_step_answer%'), 0::bigint, 'the answer itself is in it');
create temp table gone as select pg_temp.cid('R1') as one, pg_temp.cid('R2') as two;
grant select on gone to authenticated;
select pg_temp.read_as(:a_owner, 'select to_jsonb(1) from public.merge_customers((select two from pg_temp.gone), (select one from pg_temp.gone), ''Same person'')') \g /dev/null
select pg_temp.read_as(:a_owner, 'select to_jsonb(1) from public.anonymise_customer((select two from pg_temp.gone), ''asked'', ''REMOVE'')') \g /dev/null
select is((select count(*) from public.next_step_answers where declined_reason_text like 'Private words%'), 0::bigint, 'and goes when the customer is removed, also what was written on a joined record');
select is((select count(*) from public.next_step_answers where declined_reason_text = 'Removed'), 2::bigint, 'the answers stay, without the words');
select throws_ok($$ update public.next_step_answers set declined_reason_text = 'Other words' $$, '42501', null, 'nobody rewrites an answer');
select throws_ok($$ update public.next_step_answers set answer = 'done' where declined_reason_text = 'Removed' $$, '42501', null, 'nor another part of an answer of a removed customer');

-- a company that is read-only can't answer, so nothing is asked
select pg_temp.aged('Text only') \g /dev/null
select pg_temp.mkjob('NX-000022', :a_branch_parent, pg_temp.cid('R3'), 0, 'completed') \g /dev/null
select is(pg_temp.shown(:a_reception, 'NX-000022') #>> '{steps,0,must_answer}', 'true', 'asked while the company is active');
savepoint paused;
alter table public.tenant_subscriptions disable trigger user;
update public.tenant_subscriptions set status = 'read_only' where tenant_id = :tenant_a;
alter table public.tenant_subscriptions enable trigger user;
select is(pg_temp.shown(:a_reception, 'NX-000022'), null, 'not while it is read-only');
rollback to paused;

-- "do not contact": the text still shows, a call does not come of it
insert into public.customer_flags (tenant_id, customer_id, flag_type_id, created_by) values (:tenant_a, pg_temp.cid('R3'), 'd9f00000-0000-4000-8000-000000000001', :a_reception);
select is(pg_temp.shown(:a_reception, 'NX-000022') #>> '{steps,0,can_call_back}', 'false', 'no day to call back is offered');
select is(pg_temp.answer(:a_reception, 'NX-000022', 'Text only', 'customer_declined', jsonb_build_object('declined_reason', 'price', 'call_back_on', pg_temp.d(-1))), 'no_contact', 'nor taken');
select is(pg_temp.answer(:a_reception, 'NX-000022', 'Text only', 'customer_declined', '{"declined_reason": "price"}'), 'ok', 'the answer alone is');

-- a rating is not told by the answer, or by the call that comes of it
select pg_temp.aged('After stars') \g /dev/null
select pg_temp.mkjob('NX-000023', :a_branch_parent, pg_temp.cid('R4'), 0, 'completed') \g /dev/null
select pg_temp.rate(pg_temp.job('NX-000023'), 5, null, 0) \g /dev/null
select is(pg_temp.answer(:a_owner, 'NX-000023', 'After stars', 'done', jsonb_build_object('call_on', pg_temp.d(0))), 'ok', 'somebody who sees ratings answers');
create function pg_temp.reads_answer(p_user uuid, p_job text) returns text language sql as $$
  select pg_temp.read_as(p_user, format('select to_jsonb(count(*)) from public.next_step_answers where job_id = %L', pg_temp.job(p_job)))::text $$;
select is(pg_temp.reads_answer(:a_reception, 'NX-000023'), '0', 'who may not see ratings does not read that answer');
select is(pg_temp.reads_answer(:a_owner, 'NX-000023'), '1', 'who may, does');
select is(pg_temp.reads_answer(:a_reception, 'NX-000022'), '1', 'and every other answer of the location is read by its desk');
-- The call looks like every other one: it carries what to say. What it came after is told nowhere: not by the
-- rule, not by the activity log, and not by a second answer.
select is((select note from public.follow_up_items where customer_id = pg_temp.cid('R4') and kind = 'next_step_call'), 'After stars', 'the call says what to say, as every other');
select is(pg_temp.read_as(:a_reception, 'select to_jsonb(array(select distinct shown_after from public.next_step_rules where shown_after = ''rating_received''))'), '[]', 'who may not see ratings does not read which rules follow a rating');
select is(pg_temp.read_as(:a_owner, 'select to_jsonb(array(select distinct shown_after from public.next_step_rules where shown_after = ''rating_received''))'), '["rating_received"]', 'who may, does');
select isnt(pg_temp.read_as(:a_reception, 'select to_jsonb(count(*)) from public.next_step_rules'), '0', 'and the other rules are read by all');
select is((select count(*) from public.activity_log where action like 'jobs.next_step_answer%' and new_values ->> 'shown_after' = 'rating_received'), 0::bigint, 'nor does the activity log tell');
select is(pg_temp.answer(:a_reception, 'NX-000023', 'After stars', 'done', jsonb_build_object('call_on', pg_temp.d(0))), 'not_there', 'nor "somebody answered it already"');
select is(pg_temp.answer(:a_field2, 'NX-000022', 'Text only', 'not_now'), 'not_there', 'also not to somebody without a part in the order');
select is(pg_temp.answer(:a_owner, 'NX-000023', 'After stars', 'done', jsonb_build_object('call_on', pg_temp.d(0))), 'ok', 'who may see it is not told off');
-- a call for today is not late the moment it is written
select is(app.next_step_due('2027-01-10', '2027-01-10 02:00+00', 'Asia/Kolkata'), '2027-01-10 03:30+00'::timestamptz, 'before nine: at nine');
select is(app.next_step_due('2027-01-10', '2027-01-10 05:00+00', 'Asia/Kolkata'), '2027-01-10 06:00+00'::timestamptz, 'after nine: an hour from now');
select is(app.next_step_due('2027-01-10', '2027-01-10 18:00+00', 'Asia/Kolkata'), '2027-01-10 18:29+00'::timestamptz, 'late in the evening: before the day is over');
select is(app.next_step_due('2027-01-10', '2027-01-10 18:29:30+00', 'Asia/Kolkata'), '2027-01-10 18:29:30+00'::timestamptz, 'never before now');
select is(app.next_step_due('2027-01-12', '2027-01-10 05:00+00', 'Asia/Kolkata'), '2027-01-12 03:30+00'::timestamptz, 'another day: at nine');
-- a field person with the right to see ratings, but no longer at that location
savepoint moved;
insert into public.branch_workspaces (tenant_id, branch_id, workspace_id, is_enabled) values (:tenant_a, :a_branch_child, :ws_pd, true) on conflict (branch_id, workspace_id) do update set is_enabled = true;
select pg_temp.aged('After stars') \g /dev/null
update public.tenant_settings set rating_visibility = 'by_role' where tenant_id = :tenant_a;
select pg_temp.grant_key(:a_field1, 'messaging.view_ratings', true) \g /dev/null
select pg_temp.did('NX-000024', :a_branch_child, 0, :a_reception, :a_field1) \g /dev/null
select pg_temp.rate(pg_temp.job('NX-000024'), 5, null, 0) \g /dev/null
select is(pg_temp.steps(:a_field1, 'NX-000024'), 'After stars', 'the field person who may see ratings there');
update public.staff_branches set is_active = false where staff_id = :a_field1 and branch_id = :a_branch_child;
select is(pg_temp.steps(:a_field1, 'NX-000024'), '', 'not once the location is no longer theirs');
rollback to moved;

-- closed places
select pg_temp.mkjob('NX-000025', :a_branch_parent, pg_temp.cid('R5'), 0, 'completed') \g /dev/null
select pg_temp.aged('Plan') \g /dev/null
savepoint closed;
update public.branch_workspaces set is_enabled = false where branch_id = :a_branch_parent and workspace_id = :ws_pd;
select is(pg_temp.steps(:a_owner, 'NX-000025'), '', 'not where the workspace is off at the location');
rollback to closed;
update public.workspaces set is_active = false where id = :ws_pd;
select is(pg_temp.steps(:a_owner, 'NX-000025'), '', 'nor where the workspace is closed');
rollback to closed;
select pg_temp.aged('Elsewhere') \g /dev/null
select is(pg_temp.steps(:a_owner, 'NX-000025'), 'Elsewhere', 'a new order elsewhere');
savepoint shut;
alter table public.branches disable trigger user;
update public.branches set is_active = false where id = :a_branch_parent;
alter table public.branches enable trigger user;
select is(pg_temp.steps(:a_owner, 'NX-000025'), '', 'not at a location that is closed');
rollback to shut;
-- the area "orders" is off for this person at this location
savepoint area;
select is(pg_temp.steps(:a_manager, 'NX-000025'), 'Elsewhere', 'another person at the desk reads it');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area, created_by) values (:tenant_a, :a_manager, :a_branch_parent, 'jobs', :a_owner);
select is(pg_temp.shown(:a_manager, 'NX-000025'), null, 'not where orders are switched off for this person');
rollback to area;
-- no number: no message, and no form that finds the customer by it
update public.customers set mobile = null where id = pg_temp.cid('R5');
select is(pg_temp.steps(:a_owner, 'NX-000025'), '', 'no new order for a customer without a number: the form finds them by it');
select pg_temp.aged('Message') \g /dev/null
select is(pg_temp.shown(:a_owner, 'NX-000025'), null, 'and no message');

-- the Owner can always switch a suggestion off
savepoint off;
update public.workspaces set is_active = false where id = :ws_ls;
select is(pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Elsewhere'), 'suggestion_text', 'Elsewhere', 'action', 'new_first_entry', 'action_workspace_id', :ws_ls, 'is_active', false)), 'ok', 'off, though its workspace is closed');
select is(pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Elsewhere'), 'suggestion_text', 'Elsewhere', 'action', 'new_first_entry', 'action_workspace_id', :ws_ls)), 'action_workspace_invalid', 'but not on again');
select is(pg_temp.save(:a_owner, jsonb_build_object('suggestion_text', 'New one', 'action', 'new_first_entry', 'action_workspace_id', :ws_ls, 'is_active', false)), 'action_workspace_invalid', 'nor a new one for it');
update public.message_templates set is_active = false where when_used = 'job_received' and tenant_id = :tenant_a and workspace_id = :ws_pd;
update public.message_templates set when_used = 'job_received' where id = 'd9e00000-0000-4000-8000-000000000001';
select is(pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Message'), 'suggestion_text', 'Message', 'action', 'send_template', 'action_template_id', 'd9e00000-0000-4000-8000-000000000001', 'is_active', false)), 'ok', 'off, though its message is used for something else now');
rollback to off;

-- switched on again, or for another moment: from now on, not on old orders
select pg_temp.aged('nothing') \g /dev/null
select pg_temp.mkjob('NX-000026', :a_branch_parent, pg_temp.cid('R6'), 5, 'completed') \g /dev/null
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Text only'), 'suggestion_text', 'Text only')) \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000026'), '', 'switched on again it starts from now');
select pg_temp.aged('Text only') \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000026'), 'Text only', 'one that was on all the time shows');
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Text only'), 'suggestion_text', 'Text only.')) \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000026'), 'Text only.', 'better words do not start it afresh');
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Text only.'), 'suggestion_text', 'Text only.', 'action', 'add_follow_up_call')) \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000026'), '', 'another action does');
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Text only.'), 'suggestion_text', 'Text only.', 'only_without_plan', true)) \g /dev/null
select pg_temp.aged('Text only.') \g /dev/null
select pg_temp.save(:a_owner, jsonb_build_object('id', pg_temp.step('Text only.'), 'suggestion_text', 'Text only.', 'only_without_plan', false)) \g /dev/null
select is(pg_temp.steps(:a_reception, 'NX-000026'), '', 'and so does showing it to more customers');

-- the helper behind the list tells nothing of an answer the asker can't read
create function pg_temp.has_order(p_user uuid, p_job text) returns text language sql as $$
  select pg_temp.read_as(p_user, format('select to_jsonb(app.next_step_has_order(%L))', (select id from public.next_step_answers where job_id = pg_temp.job(p_job))))::text $$;
select is(pg_temp.has_order(:a_reception, 'NX-000007'), 'true', 'the desk is told that the customer has one');
select is(pg_temp.has_order(:a_field2, 'NX-000007'), 'false', 'nobody else is');

-- who said no: a recurring order at a location the reader does not see counts too
select pg_temp.aged('Plan') \g /dev/null
savepoint far;
update public.staff_branches set is_active = false where staff_id = :a_reception and branch_id = :a_branch_child;
select pg_temp.mkjob('NX-000027', :a_branch_parent, pg_temp.cid('R7'), 0, 'completed') \g /dev/null
select pg_temp.answer(:a_reception, 'NX-000027', 'Plan', 'customer_declined', '{"declined_reason": "price"}') \g /dev/null
create temp view far_list as select r ->> 'customer_name' as name from jsonb_array_elements(pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', 'select public.next_step_declined(''{}'')') -> 'rows') r;
select is((select count(*) from far_list where name = 'R7'), 1::bigint, 'said no');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_reception, 'select public.next_step_declined(''{"search": "r7"}'')') -> 'rows')), 1::bigint, 'found by name');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_reception, 'select public.next_step_declined(''{"search": "nobody"}'')') -> 'rows')), 0::bigint, 'and only then');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_reception, format('select public.next_step_declined(jsonb_build_object(''workspace_id'', %L))', :ws_ls)) -> 'rows') r where r ->> 'customer_name' = 'R7'), 0::bigint, 'nor under another workspace');
select pg_temp.plan('31', 'R7', :a_branch_child, :ws_pd, :a_owner);
select is((select count(*) from far_list where name = 'R7'), 0::bigint, 'until there is one, wherever it is');
rollback to far;

-- "done" only for what was suggested
select pg_temp.mkjob('NX-000028', :a_branch_parent, pg_temp.cid('R8'), 0, 'completed') \g /dev/null
select pg_temp.plan('32', 'R8', :a_branch_parent, :ws_ls, :a_reception);
select is(pg_temp.answer(:a_reception, 'NX-000028', 'Plan', 'done', '{"made_plan_id": "d9a00000-0000-4000-8000-000000000032"}'), 'value_invalid', 'not with a recurring order in another workspace');
-- a form that was saved goes by the same rules of when a suggestion shows
select pg_temp.save(:a_owner, '{"suggestion_text": "Plan after stars", "shown_after": "rating_received", "action": "create_recurring_plan"}') \g /dev/null
select pg_temp.aged('Plan after stars') \g /dev/null
savepoint unseen;
select pg_temp.plan('34', 'R8', :a_branch_parent, :ws_pd, :a_reception);
select is(pg_temp.answer(:a_reception, 'NX-000028', 'Plan after stars', 'done', '{"made_plan_id": "d9a00000-0000-4000-8000-000000000034"}'), 'not_there', 'a suggestion that does not show is not used up by a form');
rollback to unseen;
select pg_temp.aged('Elsewhere') \g /dev/null
create function pg_temp.made_job(p_num text, p_customer text, p_ws uuid) returns uuid language plpgsql as $$
declare v uuid := pg_temp.mkjob(p_num, 'd1b00000-0000-4000-8000-000000000001', pg_temp.cid(p_customer), 0, 'new');
begin
  set constraints all immediate;
  alter table public.jobs disable trigger user;
  update public.jobs set workspace_id = p_ws, stage_id = (select t.id from public.workspace_stages t where t.workspace_id = p_ws order by t.sort_order limit 1), created_by = 'd1c00000-0000-4000-8000-000000000003', created_at = now() where id = v;
  alter table public.jobs enable trigger user;
  return v;
end $$;
select is(pg_temp.answer(:a_reception, 'NX-000028', 'Elsewhere', 'done', jsonb_build_object('made_job_ids', jsonb_build_array(pg_temp.made_job('NX-000029', 'R9', :ws_ls)))), 'value_invalid', 'nor with the order of another customer');
select is(pg_temp.answer(:a_reception, 'NX-000028', 'Elsewhere', 'done', jsonb_build_object('made_job_ids', jsonb_build_array(pg_temp.made_job('NX-000030', 'R8', :ws_pd)))), 'value_invalid', 'nor in another workspace than was suggested');
select is(pg_temp.answer(:a_reception, 'NX-000028', 'Elsewhere', 'done', jsonb_build_object('made_job_ids', jsonb_build_array(pg_temp.job('NX-000030'), pg_temp.made_job('NX-000031', 'R8', :ws_ls)))), 'ok', 'with the right one among those made');
select is((select made_job_id from public.next_step_answers where job_id = pg_temp.job('NX-000028')), pg_temp.job('NX-000031'), 'which the answer names');
select pg_temp.aged('Offer to go on') \g /dev/null
alter table public.recurring_plans disable trigger user;
update public.recurring_plans set status = 'expired', ended_at = now(), next_on = null, workspace_id = :ws_pd where id = 'd9a00000-0000-4000-8000-000000000032';
alter table public.recurring_plans enable trigger user;
select pg_temp.plan('33', 'R8', :a_branch_parent, :ws_pd, :a_reception);
select is(pg_temp.act(:a_reception, 'answer', '{"plan_id": "d9a00000-0000-4000-8000-000000000032", "answer": "done", "made_plan_id": "d9a00000-0000-4000-8000-000000000033"}'::jsonb || jsonb_build_object('rule_id', pg_temp.step('Offer to go on')), 'next_step_action'), 'ok', 'an ended one is started again');
select is((select row(recurring_plan_id, made_plan_id)::text from public.next_step_answers where recurring_plan_id = 'd9a00000-0000-4000-8000-000000000032'), '(d9a00000-0000-4000-8000-000000000032,d9a00000-0000-4000-8000-000000000033)', 'the answer names the ended one and the new one');

-- ---------------------------------------------------------------- 8. a company is removed with everything of M9
set constraints all immediate;
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_a), 'answers and suggestions do not stop the removal of a company');

select * from finish();
rollback;
