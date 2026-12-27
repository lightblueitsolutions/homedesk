-- M7, recurring orders: making a plan, the confirm call, skipping and moving dates, pausing,
-- resuming, changing, cancelling; who may do it; what closes, merges or goes away under a plan.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql
select no_plan();

-- ============================================================================ the plan's dates
create function pg_temp.dates(p_more text) returns text language plpgsql as $$
declare v public.recurring_plans; v_out text;
begin
  v := jsonb_populate_record(null::public.recurring_plans, p_more::jsonb);
  select string_agg(to_char(d, 'DD Mon'), ', ' order by d) into v_out from app.recurring_dates(v, v.first_on, v.ends_on) d;
  return v_out;
end;
$$;
select is(pg_temp.dates('{"repeat_every": 1, "repeat_unit": "month", "day_of_month": 28, "first_on": "2027-01-28", "ends_on": "2027-06-30"}'),
  '28 Jan, 28 Feb, 28 Mar, 28 Apr, 28 May, 28 Jun', 'day 28 in long and short months');
select is(pg_temp.dates('{"repeat_every": 1, "repeat_unit": "month", "day_of_month": 5, "first_on": "2027-01-10", "ends_on": "2027-04-05"}'),
  '05 Feb, 05 Mar, 05 Apr', 'the first 5th on or after the first date; the last day counts');
select is(pg_temp.dates('{"repeat_every": 3, "repeat_unit": "month", "day_of_month": 5, "first_on": "2027-01-10", "ends_on": "2027-12-31"}'),
  '05 Feb, 05 May, 05 Aug, 05 Nov', 'every three months, counted from the first one');
select is(pg_temp.dates('{"repeat_every": 2, "repeat_unit": "week", "first_on": "2027-12-20", "ends_on": "2028-01-31"}'),
  '20 Dec, 03 Jan, 17 Jan, 31 Jan', 'every two weeks across the new year');
select is(pg_temp.dates('{"repeat_every": 10, "repeat_unit": "day", "first_on": "2028-02-19", "ends_on": "2028-03-10"}'),
  '19 Feb, 29 Feb, 10 Mar', 'every ten days in a leap year');
select is((select count(*)::int from app.recurring_dates(jsonb_populate_record(null::public.recurring_plans,
  '{"repeat_every": 1, "repeat_unit": "day", "first_on": "2027-01-01", "ends_on": "2027-12-31"}'), '2027-03-01', '2027-03-31')), 31, 'any part of a daily plan');

-- ================================================================================ making a plan
select is(pg_temp.act(:a_field1, 'create', pg_temp.form()), 'not_allowed', 'a person without the permission makes no plan');
select is(pg_temp.act(:b_owner, 'create', pg_temp.form()), 'not_allowed', 'nor does another company');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('branch_id', :a_branch_child))), 'not_allowed', 'nor for a location that is not theirs');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form() - 'ends_on'), 'end_date_required', 'an end date is always needed');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('ends_on', (:'fifth'::date + interval '12 months 1 day')::date))), 'plan_too_long', 'longer than twelve months is refused');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('ends_on', :'today'::date))), 'end_before_first', 'an end before the first date too');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('first_on', :'today'::date - 1))), 'first_date_past', 'and a first date that has passed');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"day_of_month": 29}')), 'day_of_month_invalid', 'a day of the month is 1 to 28');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form() - 'day_of_month'), 'day_of_month_invalid', 'and has to be given for a monthly plan');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"repeat_every": 0}')), 'repeat_invalid', 'every 0 months is nothing');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"days_ahead": 31}')), 'days_ahead_invalid', 'at most 30 days ahead');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"needs_text": "  "}')), 'needs_required', 'what is needed has to be written');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"address_id": null}')), 'address_required', 'a standing order needs an address');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"address_id": "d7100000-0000-4000-8000-000000000002"}')), 'address_invalid', 'of this customer');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"expected_amount": -1}')), 'amount_invalid', 'no negative amount');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('signed_by_staff_id', :b_owner))), 'signer_invalid', 'the person who signed the customer up works here');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"customer_id": "e2d00000-0000-4000-8000-000000000001"}')), 'customer_invalid', 'another company''s customer');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('first_on', :'fifth'::date + 1, 'ends_on', :'fifth'::date + 10))), 'no_dates', 'a plan in which no date falls');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form()), 'saved', 'the front desk makes a plan');
select pg_temp.last_id() as p1 \gset
select is(pg_temp.plan_says(:'p1'), 'awaiting_confirmation next -', 'it waits for the customer');
select is(pg_temp.items(:'p1'), 'recurring_confirm open', 'with a confirm call on the follow-up list');
select is((select concat_ws(' ', assigned_staff_id, branch_id, due_at <= now()) from public.follow_up_items where recurring_plan_id = :'p1'),
  :a_reception || ' ' || :a_branch_parent || ' t', 'for the person who signed them up, now');
select is((select string_agg(change_kind, ',') from public.recurring_plan_changes where plan_id = :'p1'), 'created', 'history begins');
select is((select created_by from public.recurring_plans where id = :'p1'), :a_reception::uuid, 'and says who');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form('{"plan_type": "reminder", "address_id": null}')), 'saved', 'a reminder plan needs no address');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_id = :'p1' and action = 'jobs.recurring_plan.created'), 'and all of it is in the audit trail');

-- ============================================================================= the confirm call
select is(pg_temp.act(:a_field1, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'confirmed')), 'plan_not_found', 'not everyone may answer for the customer');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'maybe')), 'outcome_invalid', 'only the five answers');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'call_later')), 'next_call_required', 'call later needs a time');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'call_later', 'next_call_at', now() + interval '2 days')), 'saved', 'call later');
select is((select status || ' ' || (due_at > now() + interval '47 hours')::text from public.follow_up_items where recurring_plan_id = :'p1'), 'open true', 'moves the call');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'no_answer')), 'saved', 'no answer, once');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'not_reachable')), 'saved', 'not reachable, twice');
select is(pg_temp.plan_says(:'p1') || (select unreachable_in_row from public.recurring_plans where id = :'p1'), 'awaiting_confirmation next -2', 'still waiting');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'call_later', 'next_call_at', now() + interval '1 day')), 'saved', 'the customer picks up');
select is((select unreachable_in_row::int from public.recurring_plans where id = :'p1'), 0, 'and the count starts again');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p1', 'outcome', 'confirmed')), 'saved', 'the customer says yes');
select is(pg_temp.plan_says(:'p1'), 'active next ' || :'fifth', 'the plan runs from its first date');
select is(pg_temp.items(:'p1'), 'recurring_confirm done', 'and the call is done');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('item_id', (select id from public.follow_up_items where recurring_plan_id = :'p1'), 'outcome', 'confirmed')), 'item_closed', 'a second person who presses Confirmed is told');

-- Three in a row.
select pg_temp.act(:a_reception, 'create', pg_temp.form()); select pg_temp.last_id() as p2 \gset
select pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', o)) from unnest(array['no_answer', 'no_answer']) o;
select is(pg_temp.told(:'p2', 'jobs.recurring_paused'), 0, 'nobody is told after two');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', 'no_answer')), 'saved', 'the third');
select is(pg_temp.plan_says(:'p2'), 'paused unreachable next -', 'pauses the plan');
select is(pg_temp.items(:'p2'), 'recurring_confirm cancelled', 'takes the call off the list');
select ok(exists (select 1 from public.notifications where record_id = :'p2' and event_key = 'jobs.recurring_paused' and recipient_staff_id = :a_manager), 'the branch manager is told');
select ok(exists (select 1 from public.notifications where record_id = :'p2' and event_key = 'jobs.recurring_paused' and recipient_staff_id = :a_reception), 'and the person who signed them up');
select ok((select bool_and(params::text !~* 'plan customer|97000') from public.notifications where record_id = :'p2'), 'without the customer''s name or number');
select is(pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', :'p2')), 'reason_required', 'resuming needs a reason');
select is(pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', :'p2', 'reason', 'New number')), 'saved', 'the manager resumes it');
select is(pg_temp.plan_says(:'p2') || ' / ' || pg_temp.items(:'p2'), 'awaiting_confirmation next - / recurring_confirm cancelled, recurring_confirm open', 'it waits for the customer again, with a new call');

-- Declined.
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', 'declined')), 'reason_required', 'a no needs its reason');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', 'declined', 'declined_reason', 'other')), 'reason_required', 'and other needs words');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', 'declined', 'declined_reason', 'price', 'call_back_on', :'today'::date - 1)), 'call_back_invalid', 'a call-back in the past');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'p2', 'outcome', 'declined', 'declined_reason', 'price', 'call_back_on', :'today'::date + 30)), 'saved', 'the customer says no');
select is((select concat_ws(' ', status, declined_reason, call_back_on, ended_at is not null) from public.recurring_plans where id = :'p2'), 'declined price ' || (:'today'::date + 30) || ' t', 'the plan ends with the reason');
select is((select kind || ' ' || status || ' ' || (due_at at time zone 'Asia/Kolkata')::date from public.follow_up_items where recurring_plan_id = :'p2' and kind = 'declined_recurring_callback'),
  'declined_recurring_callback open ' || (:'today'::date + 30), 'and a call for the day they asked for');
select is(pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', :'p2', 'reason', 'x')), 'plan_ended', 'an ended plan stays ended');

-- =================================================================== who signed the customer up
-- The signer earns by the recurring rule for as long as the plan runs, so nobody may put themselves there later.
select pg_temp.act(:a_reception, 'create', pg_temp.form()) as r \gset
select pg_temp.last_id() as signed \gset
select is(pg_temp.act(:a_reception, 'edit', jsonb_build_object('plan_id', :'signed', 'edits', 0, 'reason', 'Wrong name', 'signed_by_staff_id', :a_manager)),
  'saved', 'before the customer said yes, a wrong signer can be put right');
select is(pg_temp.act(:a_reception, 'call', jsonb_build_object('plan_id', :'signed', 'outcome', 'confirmed')), 'saved', 'the customer says yes');
select is(pg_temp.act(:a_owner, 'edit', jsonb_build_object('plan_id', :'signed', 'edits', (select edits from public.recurring_plans where id = :'signed'), 'reason', 'Mine now', 'signed_by_staff_id', :a_reception)),
  'signer_fixed', 'afterwards the signer stays');
select throws_like(format('update public.recurring_plans set signed_by_staff_id = %L where id = %L', :a_reception, :'signed'), '%signed the customer up cannot change%', 'also in the table itself');
select is(pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'signed', 'reason', 'Away')) || pg_temp.act(:a_reception, 'resume', jsonb_build_object('plan_id', :'signed', 'reason', 'Back')),
  'savedsaved', 'paused and resumed');
select is((select signed_by_staff_id from public.recurring_plans where id = :'signed'), :a_manager::uuid, 'the signer is the same after that');
select is(pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'signed', 'reason', 'Not needed')), 'saved', 'ended, so the rest of this file has its own plans only');

-- ===================================================================== skip, move, pause, resume
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth')), 'reason_required', 'skipping needs a reason');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth'::date + 1, 'reason', 'Away')), 'date_invalid', 'only a date of the plan');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'reason', 'Away')), 'saved', 'one date skipped');
select is(pg_temp.plan_says(:'p1'), 'active next ' || (:'fifth'::date + interval '1 month')::date, 'the plan goes on with the next one');
select is((select concat_ws(' ', state, new_on, reason, changed_by) from public.recurring_plan_dates where plan_id = :'p1'), 'skipped Away ' || :a_reception, 'the date says why and who');
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'new_on', :'fifth'::date + 3, 'reason', 'Back early')), 'saved', 'the same date moved instead');
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'new_on', :'today'::date - 1, 'reason', 'x')), 'date_past', 'not into the past');
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'new_on', :'fifth'::date + 400, 'reason', 'x')), 'date_too_late', 'nor long after the plan ends');
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (:tenant_a, :a_branch_parent, :'fifth'::date + 4, 'Test holiday');
select is(pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'p1', 'original_on', :'fifth', 'new_on', :'fifth'::date + 4, 'reason', 'x')), 'date_closed', 'nor to a day the location is closed');
select is((select string_agg(change_kind || ' ' || coalesce(new_on - :'fifth'::date, 0), ', ' order by created_at, change_kind desc) from public.recurring_plan_changes where plan_id = :'p1' and affected_on is not null),
  'skip_date 0, change_date 3', 'both steps stay in the history');
select is((select due_on from public.recurring_plans where id = :'p1'), :'fifth'::date + 1, 'the run looks again two days before the moved date');
select is(pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'p1')), 'reason_required', 'a pause needs a reason');
select is(pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'p1', 'reason', 'On holiday')), 'saved', 'paused');
select is(pg_temp.plan_says(:'p1'), 'paused person next -', 'nothing comes next');
select is(pg_temp.act(:a_reception, 'pause', jsonb_build_object('plan_id', :'p1', 'reason', 'x')), 'plan_not_active', 'twice is refused');
select is(pg_temp.act(:a_reception, 'skip_date', jsonb_build_object('plan_id', :'p1', 'original_on', (:'fifth'::date + interval '1 month')::date, 'reason', 'x')), 'saved', 'a date can be skipped while it is paused');
select is(pg_temp.act(:a_reception, 'resume', jsonb_build_object('plan_id', :'p1', 'reason', 'Back')), 'saved', 'resumed');
select is(pg_temp.plan_says(:'p1'), 'active next ' || (:'fifth'::date + interval '2 months')::date, 'the next date that is not skipped or moved');
select is((select due_on from public.recurring_plans where id = :'p1'), :'fifth'::date + 1, 'and the moved one is still to come');

-- =================================================================================== changing it
select (select edits from public.recurring_plans where id = :'p1') as edits \gset
select is(pg_temp.act(:a_reception, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits, 'needs_text', 'Twelve boxes')), 'reason_required', 'a change needs a reason');
select is(pg_temp.act(:a_reception, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits, 'reason', 'More', 'needs_text', 'Twelve boxes', 'days_ahead', 3)), 'saved', 'what is needed and the days ahead');
select is((select concat_ws(' ', needs_text, days_ahead, due_on) from public.recurring_plans where id = :'p1'), 'Twelve boxes 3 ' || :'fifth'::date, 'saved, and the run looks a day earlier');
select is(pg_temp.act(:a_manager, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits, 'reason', 'Fewer', 'needs_text', 'Eight boxes')), 'plan_changed', 'a second person with the old page open is told');
select is((select needs_text from public.recurring_plans where id = :'p1'), 'Twelve boxes', 'and overwrites nothing');
select is(pg_temp.act(:a_manager, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits + 1, 'reason', 'x', 'needs_text', 'Twelve boxes')), 'nothing_changed', 'a change that changes nothing');
select is(pg_temp.act(:a_manager, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits + 1, 'reason', 'x', 'ends_on', (:'fifth'::date + interval '13 months')::date)), 'plan_too_long', 'a plan cannot be stretched beyond the longest length');
select is(pg_temp.act(:a_manager, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits + 1, 'reason', 'Tenth is better', 'day_of_month', 10, 'first_on', (:'fifth'::date + interval '2 months 5 days')::date)), 'saved', 'another day of the month');
select is(pg_temp.plan_says(:'p1'), 'active next ' || (:'fifth'::date + interval '2 months 5 days')::date, 'from the date given');
select is(pg_temp.act(:a_manager, 'edit', jsonb_build_object('plan_id', :'p1', 'edits', :edits + 2, 'reason', 'x', 'ends_on', (:'fifth'::date + interval '12 months 1 day')::date)), 'plan_too_long', 'the longest length still counts from the very first date');
select ok((select details ? 'day_of_month' and not details ? 'needs_text' from public.recurring_plan_changes where plan_id = :'p1' and change_kind = 'edit' order by created_at desc, details ? 'day_of_month' desc limit 1), 'the history says what changed');

-- ===================================================================================== cancelling
select is(pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'p1')), 'reason_required', 'cancelling needs a reason');
select is(pg_temp.act(:a_reception, 'cancel', jsonb_build_object('plan_id', :'p1', 'reason', 'Moved away')), 'saved', 'cancelled');
select is((select concat_ws(' ', status, end_reason, coalesce(due_on::text, '-')) from public.recurring_plans where id = :'p1'), 'cancelled Moved away -', 'for good');
select is(pg_temp.act(:a_reception, a, jsonb_build_object('plan_id', :'p1', 'reason', 'x', 'original_on', :'fifth', 'new_on', :'fifth', 'edits', 9, 'outcome', 'confirmed')), 'plan_ended', a || ' on an ended plan')
from unnest(array['edit', 'pause', 'resume', 'cancel', 'skip_date', 'change_date', 'call']) a;

-- =========================================================== what closes or goes away under a plan
select pg_temp.confirmed() as p3 \gset
select pg_temp.confirmed(jsonb_build_object('customer_id', :cust2, 'address_id', 'd7100000-0000-4000-8000-000000000002')) as p4 \gset
update public.branch_workspaces set is_enabled = false where branch_id = :a_branch_parent and workspace_id = :'ws';
select is(pg_temp.plan_says(:'p3'), 'paused workspace_closed next -', 'a workspace the location no longer offers pauses its plans');
select is(pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', :'p3', 'reason', 'x')), 'workspace_closed', 'which stay paused as long as it is closed');
select is((select params ->> 'count' from public.notifications where event_key = 'jobs.recurring_paused_many' and recipient_staff_id = :a_manager), '3', 'one alert for all of them, also the one that still waits for its customer');
select is((select count(*)::int from public.recurring_plan_changes where plan_id = :'p3' and change_kind = 'auto_pause' and details ->> 'kind' = 'workspace_closed'), 1, 'the history says HomeDesk did it, and why');
update public.branch_workspaces set is_enabled = true where branch_id = :a_branch_parent and workspace_id = :'ws';
select is(pg_temp.plan_says(:'p3'), 'paused workspace_closed next -', 'opened again, a person decides');
select is(pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', p, 'reason', 'Open again')), 'saved', 'and resumes it') from unnest(array[:'p3', :'p4']) p;
update public.workspaces set is_active = false where id = :'ws';
select is(pg_temp.plan_says(:'p3'), 'paused workspace_closed next -', 'a workspace switched off for the company too');
update public.workspaces set is_active = true where id = :'ws';
select pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', p, 'reason', 'Open again')) from unnest(array[:'p3', :'p4']) p;

-- A flag that stops contact.
insert into public.flag_types (id, tenant_id, name, tone, stops_contact) values ('d7200000-0000-4000-8000-000000000001', :tenant_a, 'Do not contact', 'danger', true);
insert into public.customer_flags (tenant_id, customer_id, flag_type_id) values (:tenant_a, :cust2, 'd7200000-0000-4000-8000-000000000001');
select is(pg_temp.plan_says(:'p4') || ' / ' || pg_temp.plan_says(:'p3'), 'paused no_contact next - / active next ' || :'fifth', 'a customer who asked not to be contacted: only their plan stops');
select is(pg_temp.items(:'p4'), 'recurring_confirm done, recurring_problem open', 'and the desk gets a task');
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('customer_id', :cust2, 'address_id', 'd7100000-0000-4000-8000-000000000002'))), 'no_contact', 'no new plan for them either');
update public.customer_flags set removed_at = now(), remove_reason = 'Asked again' where customer_id = :cust2;
select is(pg_temp.act(:a_reception, 'resume', jsonb_build_object('plan_id', :'p4', 'reason', 'Asked again')), 'saved', 'the flag gone, it can be resumed');
select is(pg_temp.items(:'p4'), 'recurring_confirm done, recurring_problem done', 'and the task is done');

-- Two records of one customer become one.
select is(pg_temp.act(:a_reception, 'create', pg_temp.form(jsonb_build_object('customer_id', :cust2, 'address_id', 'd7100000-0000-4000-8000-000000000002'))), 'saved', 'one more, not confirmed');
select pg_temp.last_id() as p5 \gset
select pg_temp.login_as(:a_owner);
select public.merge_customers(:cust, :cust2, 'Same person') is not null as merged \gset
select set_config('request.jwt.claims', '', true);
select is((select count(*)::int from public.recurring_plans where customer_id = :cust and id in (:'p4', :'p5')), 2, 'plans follow the customer who remains');
select is((select customer_id from public.follow_up_items where recurring_plan_id = :'p5' and status = 'open'), :cust::uuid, 'and so do their calls');
select ok(exists (select 1 from public.recurring_plan_changes where plan_id = :'p4' and change_kind = 'customer_merged'), 'the history says so');
select throws_ok(format('update public.recurring_plans set customer_id = %L where id = %L', 'd1d00000-0000-4000-8000-000000000001', :'p4'), '42501', null, 'any other change of customer is refused');

-- The plan's address or its customer removed.
select pg_temp.login_as(:a_owner);
select public.anonymise_customer(:cust, 'Asked for it', 'REMOVE') is not null as gone \gset
select set_config('request.jwt.claims', '', true);
select is((select string_agg(distinct status, ',') from public.recurring_plans where id in (:'p3', :'p4', :'p5')), 'cancelled', 'a removed customer has no running plan');
select is((select count(*)::int from public.recurring_plans where customer_id = :cust and (needs_text <> 'Removed' or approval_note is not null or declined_reason_text is not null)), 0, 'and nothing they asked for stays readable, in old plans too');
select is((select count(*)::int from public.follow_up_items where customer_id = :cust and status = 'open'), 0, 'nobody is told to call them');

-- ============================================================================ switched off, closed
insert into public.customers (id, tenant_id, mobile, name) values ('d7000000-0000-4000-8000-000000000003', :tenant_a, '+919700070003', 'Plan customer three');
insert into public.customer_addresses (id, tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code) values
  ('d7100000-0000-4000-8000-000000000003', :tenant_a, 'd7000000-0000-4000-8000-000000000003', '3 Test Road', 'Kochi', 'IN-KL', 'IN', '682001');
create function pg_temp.third() returns jsonb language sql as $$ select '{"customer_id": "d7000000-0000-4000-8000-000000000003", "address_id": "d7100000-0000-4000-8000-000000000003"}'::jsonb $$;
select pg_temp.confirmed(pg_temp.third()) as p6 \gset
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_a, 'recurring_orders', 'off', 'Test') on conflict (tenant_id, module_key) do update set override_state = 'off';
select is(pg_temp.act(:a_reception, a, pg_temp.form(pg_temp.third()) || jsonb_build_object('plan_id', :'p6', 'reason', 'x', 'edits', 0)), 'module_off', a || ' while the company has it switched off')
from unnest(array['create', 'edit', 'pause', 'cancel']) a;
select pg_temp.login_as(:a_owner);
update public.branch_workspaces set is_enabled = false where branch_id = :a_branch_parent and workspace_id = :'ws';
select set_config('request.jwt.claims', '', true);
select is(pg_temp.plan_says(:'p6'), 'paused workspace_closed next -', 'closing a workspace still works, and still pauses');
update public.branch_workspaces set is_enabled = true where branch_id = :a_branch_parent and workspace_id = :'ws';
update public.tenant_module_overrides set override_state = 'on' where tenant_id = :tenant_a and module_key = 'recurring_orders';
select pg_temp.act(:a_manager, 'resume', jsonb_build_object('plan_id', :'p6', 'reason', 'Open again'));

-- Jobs switched off for one person at one location.
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_reception, :a_branch_parent, 'jobs');
select is(pg_temp.act(:a_reception, a, pg_temp.form(pg_temp.third()) || jsonb_build_object('plan_id', :'p6', 'reason', 'x', 'edits', 0)), case a when 'create' then 'not_allowed' else 'plan_not_found' end, a || ' by a person for whom orders are switched off there')
from unnest(array['create', 'edit', 'pause', 'cancel']) a;
update public.staff_module_exclusions set is_active = false where staff_id = :a_reception;

-- The other items of a plan are ticked off with one tap.
insert into public.follow_up_items (id, tenant_id, branch_id, kind, customer_id, recurring_plan_id, due_at, dedupe_key)
values ('d7300000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, 'plan_expired_message', 'd7000000-0000-4000-8000-000000000003', :'p6', now(), 'test-message'),
       ('d7300000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, 'win_back', 'd7000000-0000-4000-8000-000000000003', null, now(), 'test-win-back');
select is(pg_temp.act(:a_field1, 'item_done', '{"item_id": "d7300000-0000-4000-8000-000000000001", "outcome": "sent"}'), 'item_not_found', 'not by somebody without the list');
select is(pg_temp.act(:a_reception, 'item_done', '{"item_id": "d7300000-0000-4000-8000-000000000001", "outcome": "eaten"}'), 'outcome_invalid', 'with a result that exists');
select is(pg_temp.act(:a_reception, 'item_done', '{"item_id": "d7300000-0000-4000-8000-000000000001", "outcome": "sent"}'), 'saved', 'the ended-plan message was sent');
select is(pg_temp.act(:a_reception, 'item_done', '{"item_id": "d7300000-0000-4000-8000-000000000001", "outcome": "sent"}'), 'item_closed', 'once');
select is(pg_temp.act(:a_reception, 'item_done', '{"item_id": "d7300000-0000-4000-8000-000000000002", "outcome": "done"}'), 'item_kind_invalid', 'calls are not ticked off here');

-- Nobody writes these tables past the door.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok('update public.recurring_plans set needs_text = ''x''', '42501', null, 'plans are changed by the door only');
select throws_ok('insert into public.recurring_plan_dates (tenant_id, plan_id, original_on, state, reason) select tenant_id, id, first_on, ''skipped'', ''x'' from public.recurring_plans limit 1', '42501', null, 'and so are their dates');
reset role;
select set_config('request.jwt.claims', '', true);
update public.branches set is_active = false where id = :a_branch_parent;
select is(pg_temp.plan_says(:'p6'), 'paused location_closed next -', 'a closed location pauses its plans');

select * from finish();
rollback;
