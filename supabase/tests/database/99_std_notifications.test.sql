-- Standard 6.1 section 11 (thread E): one dispatcher, event switches per channel, company texts.
-- DL-3520..DL-3531, DL-5251, cards TC-P22M4-10 and TC-P10M11-01..04.
-- Covers: push defaults equal the old push list; the dispatcher marks alerts whose push is off as
-- handled, queues email only when the company and the event have it on; the push run takes an
-- event switched on by the company; event switches (who may, in-app always on, unknown events,
-- logged); texts (unknown placeholders refused, limits, reset, logged); the company email switch
-- closes waiting emails; the email run reads the company's text and takes each email once; reading
-- rules and two-company separation.
begin;
\ir _fixtures.psql

select plan(60);

create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create function pg_temp.act(p_session uuid, p_action text, p_args jsonb) returns text
language sql as $$
  select pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', p_session, p_action, p_args))
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_field1) as field, pg_temp.session_of(:b_owner) as b_owner;
reset role;

-- ===========================================================================
-- 1. Catalogue and dispatcher (11.1, 11.3)
-- ===========================================================================

select is((select array_agg(event_key order by event_key) from app.notification_catalogue() where push_default),
          (select array_agg(e order by e) from unnest(app.push_events()) e),
          'push is on by default for exactly the events that pushed before');
-- The whole list as it is live. The unit test of src/core/notifications/catalogue.ts reads these lines, so the page, this
-- test and the database hold the same events. A new staff event gets its line here.
select results_eq('select event_key, push_default, placeholders from app.notification_catalogue() order by event_key collate "C"', $list$ select * from (values
  ('access.account_locked', true, array['staff_name']::text[]),
  ('access.backup_code_used', false, array['left']::text[]),
  ('access.company_download_asked', false, array['staff_name']::text[]),
  ('access.company_download_failed', false, array[]::text[]),
  ('access.company_download_opened', false, array['staff_name']::text[]),
  ('access.company_download_ready', false, array[]::text[]),
  ('access.contact_changed', false, array[]::text[]),
  ('access.owner_handover_cancelled', false, array['staff_name']::text[]),
  ('access.owner_handover_declined', false, array['staff_name']::text[]),
  ('access.owner_handover_done', false, array['from_name', 'to_name']::text[]),
  ('access.owner_handover_waiting', false, array['staff_name']::text[]),
  ('access.password_change_asked', false, array[]::text[]),
  ('access.role_changed', false, array['locs', 'role']::text[]),
  ('access.staff_document_expiring', false, array['date', 'name', 'type']::text[]),
  ('access.two_factor_required', false, array['from']::text[]),
  ('access.two_factor_reset', false, array[]::text[]),
  ('customers.free_delivery_ending', false, array['customer', 'ends_on']::text[]),
  ('earnings.dispute_closed', false, array['job_number']::text[]),
  ('earnings.dispute_decided', false, array['job_number']::text[]),
  ('earnings.dispute_raised', false, array['staff_name', 'job_number']::text[]),
  ('earnings.line_corrected', false, array['job_number']::text[]),
  ('earnings.signer_left', false, array['staff_name', 'count']::text[]),
  ('field.vehicle_clash_overridden', false, array['job_number']::text[]),
  ('insights.file_ready', false, array[]::text[]),
  ('insights.morning_briefing', true, array['date']::text[]),
  ('jobs.booking_request', false, array['job_number', 'workspace']::text[]),
  ('jobs.callback_due', false, array['job_number']::text[]),
  ('jobs.cancel_requested', true, array['job_number']::text[]),
  ('jobs.recurring_ending', true, array['date']::text[]),
  ('jobs.recurring_made', false, array['count', 'branch']::text[]),
  ('jobs.recurring_missed', true, array['count', 'branch']::text[]),
  ('jobs.recurring_paused', true, array[]::text[]),
  ('jobs.recurring_paused_many', true, array['count', 'branch']::text[]),
  ('jobs.complaint_assigned', true, array['complaint_number']::text[]),
  ('jobs.complaint_escalated_bm', true, array['complaint_number', 'hours']::text[]),
  ('jobs.complaint_escalated_ow', true, array['complaint_number', 'hours']::text[]),
  ('jobs.delay_not_completed', true, array['job_number', 'length', 'workspace']::text[]),
  ('jobs.delay_not_dispatched', true, array['job_number', 'length', 'workspace']::text[]),
  ('jobs.job_assigned', true, array['job_number']::text[]),
  ('jobs.job_cancelled', true, array['job_number']::text[]),
  ('jobs.job_dispatched', true, array['job_number']::text[]),
  ('jobs.new_job', false, array['job_number']::text[]),
  ('jobs.pending_lead_reminder', true, array['job_number', 'length', 'workspace']::text[]),
  ('jobs.pending_lead_waiting', true, array['job_number', 'workspace']::text[]),
  ('jobs.verification_needed', true, array['job_number']::text[]),
  ('loyalty.compensation_waiting', false, array['job_number', 'length']::text[]),
  ('messaging.announcement', false, array['title']::text[]),
  ('messaging.low_rating', true, array['job_number']::text[]),
  ('messaging.sms_credits_low', true, array['balance']::text[]),
  ('money.cash_overdue', true, array[]::text[]),
  ('money.cash_recorded_for_you', false, array[]::text[]),
  ('money.day_closed', false, array['branch', 'day', 'received', 'held', 'difference', 'reason']::text[]),
  ('money.day_closed_cash_left', false, array['branch', 'day', 'amount']::text[]),
  ('money.day_not_closed', false, array['branch', 'day']::text[]),
  ('money.driver_cash_over_limit', true, array[]::text[]),
  ('money.give_back', false, array['job_number', 'amount']::text[]),
  ('money.handover_confirmed', false, array[]::text[])
) v(k, p, w) order by k collate "C" $list$, 'the catalogue lists exactly the staff events, their push and their words');

create temp table n as
select app.notify(:tenant_a, :a_owner, 'jobs.job_assigned', '{"job_number":"LS-1"}') as pushy,
       app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-2"}') as quiet;
select ok((select pushed_at is null from public.notifications where id = (select pushy from n)),
          'an alert whose push is on waits for the push run');
select ok((select pushed_at is not null from public.notifications where id = (select quiet from n)),
          'an alert whose push is off is handled at once (never pushed)');
select is((select count(*)::int from public.notification_outbox where notification_id in ((select pushy from n), (select quiet from n))),
          0, 'no email by default');
select is((select count(*)::int from public.tenant_settings where is_email_notifications_on), 0,
          'alert emails start switched off for every company (DL-5251)');

-- ===========================================================================
-- 2. Event switches (11.3)
-- ===========================================================================

select is(pg_temp.act((select field from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"push","is_on":true}'),
          'not_allowed', 'staff without the settings right cannot switch events');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"in_app","is_on":false}'),
          'in_app_always_on', 'in-app cannot be switched off');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.nothing","channel":"push","is_on":true}'),
          'value_invalid', 'an unknown event is refused');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"sms","is_on":true}'),
          'value_invalid', 'a channel staff events do not use is refused');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"push","is_on":true}'),
          'ok', 'the Owner switches push on for new orders');
select pg_temp.login_as(:a_manager);
create temp table mgr as select app.has_permission('access.manage_settings') as may;
reset role;
select is(pg_temp.act((select manager from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"email","is_on":false}'),
          case when (select may from mgr) then 'ok' else 'not_allowed' end,
          'a manager may switch events exactly when they hold the manage-settings right');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"email","is_on":true}'),
          'ok', 'the Owner switches email on for new orders');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a
           and action = 'settings.notification_rule.updated' and created_by = :a_owner), 2,
          'every switch change is logged');
select is((select count(*)::int from public.notification_rules where tenant_id = :tenant_b and event_key = 'jobs.new_job' and is_on),
          0, 'the other company''s switches are untouched');

create temp table n3a as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-3a"}') as id;
select is((select count(*)::int from public.notification_outbox where notification_id = (select id from n3a)), 0,
          'an alert''s own email switch sends nothing while the company''s email switch is off');
select is(pg_temp.act((select owner from s), 'save_channels', '{"email":true}'), 'ok',
          'the Owner switches email on for the company');
create temp table n2 as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-3"}') as id;
select ok((select pushed_at is null from public.notifications where id = (select id from n2)),
          'switched on, a new order now waits for push');
select is((select count(*)::int from public.notification_outbox where notification_id = (select id from n2)), 1,
          'and queues one email');
select ok((select bool_or(d.notification_id = (select id from n2)) from public.push_take_due(:tenant_a, 1000) d),
          'the push run takes an event the company switched on');

-- An alert written before a switch was changed (DL-5251): never pushed late, never pushed when off.
insert into public.notifications (tenant_id, recipient_staff_id, event_key) values
  (:tenant_a, :a_owner, 'jobs.booking_request'), (:tenant_a, :a_owner, 'money.day_not_closed');
select is((select count(*)::int from public.push_take_due(:tenant_a, 1000) d join public.notifications x on x.id = d.notification_id
           where x.event_key in ('jobs.booking_request', 'money.day_not_closed')), 0,
          'an older waiting alert whose push is off is not pushed');
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.booking_request","channel":"push","is_on":true}'),
          'ok', 'the Owner switches push on for booking requests');
select is((select count(*)::int from public.push_take_due(:tenant_a, 1000) d join public.notifications x on x.id = d.notification_id
           where x.event_key = 'jobs.booking_request'), 0,
          'and the one that waited from before is not pushed late');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_a and event_key = 'money.day_not_closed'
           and pushed_at is null), 1, 'other waiting alerts are left as they are');

-- Company email switch.
select is(pg_temp.act((select manager from s), 'save_channels', '{"email":false}'), 'not_allowed',
          'only the Owner switches a whole channel');
select is(pg_temp.act((select owner from s), 'save_channels', '{"email":false}'), 'ok', 'the Owner switches email off');
select is((select count(*)::int from public.notification_outbox where tenant_id = :tenant_a and taken_at is null), 0,
          'emails waiting when email is switched off are never sent later');
create temp table n4 as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-4"}') as id;
select is((select count(*)::int from public.notification_outbox where notification_id = (select id from n4)), 0,
          'with email off for the company, the event''s own switch does not send');
select is(pg_temp.act((select owner from s), 'save_channels', '{"email":true}'), 'ok', 'the Owner switches email back on');
select is((select is_push_notifications_on from public.tenant_settings where tenant_id = :tenant_a), true,
          'switching email leaves push as it was');

-- ===========================================================================
-- 3. Texts (11.4)
-- ===========================================================================

select is(pg_temp.act((select owner from s), 'save_template',
            '{"event_key":"jobs.job_assigned","channel":"in_app","body":"Job {job_number} for {customer_name}"}'),
          'unknown_placeholder', 'a placeholder the event does not offer cannot be saved');
select is(pg_temp.act((select owner from s), 'save_template',
            '{"event_key":"jobs.job_assigned","channel":"in_app","subject":"x","body":"Job {job_number}"}'),
          'value_invalid', 'in-app texts have no subject');
select is(pg_temp.act((select owner from s), 'save_template',
            jsonb_build_object('event_key', 'jobs.job_assigned', 'channel', 'in_app', 'body', repeat('a', 301))),
          'text_too_long', 'in-app texts are at most 300 characters');
select is(pg_temp.act((select owner from s), 'save_template',
            '{"event_key":"jobs.job_assigned","channel":"sms","body":"Job {job_number}"}'),
          'value_invalid', 'SMS texts are not company texts (DLT-registered)');
select is(pg_temp.act((select owner from s), 'save_template',
            '{"event_key":"jobs.new_job","channel":"email","subject":"New order {job_number}","body":"Please open {job_number}."}'),
          'ok', 'the Owner saves an email text with known placeholders');
select is(pg_temp.act((select field from s), 'save_template',
            '{"event_key":"jobs.new_job","channel":"email","subject":"x","body":"y"}'),
          'not_allowed', 'staff without the right cannot change texts');

-- The email run reads the company's text and takes each email once.
select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-5"}');
select ok((select bool_or(d.subject = 'New order {job_number}' and d.body = 'Please open {job_number}.'
                          and d.params ->> 'job_number' = 'LS-5')
           from public.notification_email_take_due(null, 200) d),
          'the email run gets the company''s text and the alert''s values');
select is((select count(*)::int from public.notification_email_take_due(null, 200)), 0, 'each email is taken once');
update public.staff_profiles set email = 'owner-alerts@example.test' where id = :a_owner;
select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-6"}');
select ok((select bool_and(d.words ->> 'branches' = (select ts.branch_label_plural from public.tenant_settings ts where ts.tenant_id = :tenant_a)
                           and d.regional = app.regional_for(:tenant_a) and d.to_email = 'owner-alerts@example.test')
           from public.notification_email_take_due(:tenant_a, 200) d),
          'the email run gets the company''s words and formats');
select app.notify(:tenant_a, :a_field1, 'jobs.new_job', '{"job_number":"LS-7"}');
update public.staff_profiles set status = 'disabled', disabled_at = now(), email = 'field-left@example.test' where id = :a_field1;
select is((select array_agg(d.to_email) from public.notification_email_take_due(:tenant_a, 200) d), array[null]::text[],
          'a person who can no longer sign in gets no email');
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_field1;

-- Tries (DL-5252): put back when it may still go, five in all; an email a lost run took never goes twice.
create temp table n8 as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-8"}') as id;
create temp table o8 as select o.id from public.notification_outbox o where o.notification_id = (select id from n8);
create function pg_temp.takes() returns integer language sql as $$
  select count(*)::int from public.notification_email_take_due(null, 200) d where d.outbox_id = (select id from o8)
$$;
select is(pg_temp.takes(), 1, 'taken');
select public.notification_email_done((select id from o8), 'later');
select is(pg_temp.takes(), 0, 'put back: not before its waiting time is over');
update public.notification_outbox set next_try_at = now() - interval '1 second' where id = (select id from o8);
select is(pg_temp.takes(), 1, 'then taken again');
select is(pg_temp.takes(), 0, 'not while that run is still at work');
update public.notification_outbox set taken_at = now() - interval '11 minutes' where id = (select id from o8);
select is(pg_temp.takes(), 0, 'a run that never reported back: it may have gone, so it is not taken again');
select is((select outcome from public.notification_outbox where id = (select id from o8)), 'unknown', 'and that is written down');
update public.notification_outbox set done_at = null, outcome = null, taken_at = now(), try_count = 5 where id = (select id from o8);
select public.notification_email_done((select id from o8), 'later');
select is((select outcome from public.notification_outbox where id = (select id from o8)), 'failed', 'after five tries it has failed');
select is(pg_temp.takes(), 0, 'and is never taken again');
alter table public.notification_outbox disable trigger notification_outbox_defaults; -- it keeps created_at as it was
update public.notification_outbox set done_at = null, outcome = null, taken_at = null, try_count = 0,
  next_try_at = now() - interval '1 second', created_at = now() - interval '25 hours' where id = (select id from o8);
alter table public.notification_outbox enable trigger notification_outbox_defaults;
select is(pg_temp.takes(), 0, 'an email that waited a day is not sent');
select is((select outcome from public.notification_outbox where id = (select id from o8)), 'failed', 'and has failed');

-- A suspended company, and a read-only one.
select app.p4_tenant_defaults(:tenant_a);
create temp table n9 as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-9"}') as id;
update public.tenant_subscriptions set status = 'suspended', suspended_at = now() where tenant_id = :tenant_a;
select is((select array_agg(d.to_email) from public.notification_email_take_due(:tenant_a, 200) d), array[null]::text[],
          'an email still waiting when the company is suspended has no address, so it is not sent');
update public.tenant_subscriptions set status = 'read_only', suspended_at = null where tenant_id = :tenant_a;
select is(pg_temp.act((select owner from s), 'save_event_channel', '{"event_key":"jobs.new_job","channel":"push","is_on":false}'),
          'company_read_only', 'a read-only company cannot change a switch');
select is(pg_temp.act((select owner from s), 'save_template', '{"event_key":"jobs.new_job","channel":"in_app","body":"x"}'),
          'company_read_only', 'or a text');
create temp table n10 as select app.notify(:tenant_a, :a_owner, 'jobs.new_job', '{"job_number":"LS-10"}') as id;
select is((select count(*)::int from public.notification_outbox where notification_id = (select id from n10)), 1,
          'but its alerts still go out');
update public.tenant_subscriptions set status = 'active' where tenant_id = :tenant_a;

select is(pg_temp.act((select owner from s), 'save_template', '{"event_key":"jobs.new_job","channel":"email","reset":true}'),
          'ok', 'reset to the default text');
select is((select row(subject, body)::text from public.notification_templates
           where tenant_id = :tenant_a and event_key = 'jobs.new_job' and channel = 'email'), '(,)',
          'after a reset the default text is used again (row kept, text empty)');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a
           and action in ('settings.notification_template.updated', 'settings.notification_template.reset')), 2,
          'saving and resetting a text are logged');

-- ===========================================================================
-- 4. Reading rules
-- ===========================================================================

select pg_temp.login_as(:a_field1);
set local role authenticated;
select is((select count(*)::int from public.notification_templates where tenant_id = :tenant_a) > 0, true,
          'everyone in the company reads its texts (their bell uses them)');
select is((select count(*)::int from public.notification_rules where tenant_id = :tenant_b), 0,
          'nobody reads another company''s switches');
select is((select count(*)::int from public.notification_templates where tenant_id = :tenant_b), 0,
          'nobody reads another company''s texts');
reset role;

select * from finish();
rollback;
