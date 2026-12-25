-- Messaging module (Phase 1 section 11, build step 10): wa.me messages with placeholders, the
-- message log, rating links and the public rating page, the Google review prompt, who may view
-- ratings, rating settings, and web push delivery (including the pending-lead alert).
begin;
\ir _fixtures.psql

select plan(87);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

-- Calls messaging_action as the HomeDesk server would. Returns the action's data, or
-- {"key": <rule key>} when the database refuses.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb, p_ip text default '198.51.100.40') returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_out jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  v_out := public.messaging_action(v_session, p_ip::inet, p_action, p_args);
  perform set_config('request.jwt.claims', '', true);
  return coalesce(v_out -> 'data', '{}'::jsonb);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  perform set_config('request.jwt.claims', '', true);
  return jsonb_build_object('key', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;

-- A first entry made as reception through the jobs functions (as the jobs door runs them).
create function pg_temp.new_job(p_ws uuid, p_mobile text, p_name text) returns uuid
language plpgsql as $$
declare v_entry jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  perform set_config('role', 'service_role', true);
  v_entry := public.create_first_entry(jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
    'mobile', p_mobile, 'customer_name', p_name, 'order_source', 'phone', 'needs_text', 'Messaging test',
    -- The company's today (a fixed date stops being allowed once it is in the past).
    'requested_on', to_char(now() at time zone 'Asia/Kolkata', 'YYYY-MM-DD'), 'requested_window', '10 to 11 AM',
    'new_address', jsonb_build_object('address_text', '9 Message Road', 'pin_code', '682020')));
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return (v_entry -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

-- Marks a job Completed directly (the jobs module's own tests cover how completion is reached).
create function pg_temp.complete(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.tenant_id = j.tenant_id
                                       and s.workspace_id = j.workspace_id and s.tag = 'completed'),
                           completed_at = now(), is_pending_lead = false
  where j.id = p_job
$$;

create temp table t (name text primary key, id uuid);
insert into t values ('iv', pg_temp.new_job(:ws_iv, '9811100851', 'Asha Message'));
insert into t values ('pd', pg_temp.new_job(:ws_pd, '9811100852', 'Bala Message'));
create temp table tpl as
select t.when_used, t.id, t.workspace_id from public.message_templates t
where t.tenant_id = :tenant_a and t.workspace_id in (:ws_iv, :ws_pd) and t.is_active;

-- ------------------------------------------------------------------ the doors are server-only
select ok(not has_function_privilege('authenticated', 'public.messaging_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the messaging door themselves');
select ok(not has_function_privilege('anon', 'public.messaging_action(uuid, inet, text, jsonb)', 'execute'),
  'nor can visitors');
select ok(not has_function_privilege('anon', 'public.rating_page(text)', 'execute')
          and not has_function_privilege('authenticated', 'public.rating_page(text)', 'execute')
          and not has_function_privilege('anon', 'public.submit_rating(text, smallint, smallint, smallint, text)', 'execute'),
  'the rating page functions run only through the HomeDesk server');
select ok(not has_function_privilege('authenticated', 'public.push_take_due(uuid, integer)', 'execute'),
  'only the server hands out pushes');
select ok(not has_column_privilege('authenticated', 'public.rating_links', 'token_hash', 'select'),
  'signed-in users never read the hash of a rating link code');
select ok(not has_table_privilege('authenticated', 'public.message_log', 'insert')
          and not has_table_privilege('authenticated', 'public.ratings', 'insert'),
  'signed-in users cannot write the message log or ratings directly');

-- ------------------------------------------------------------------ wa.me message with placeholders
update public.message_templates set message_text =
  'Hi {customer name} ({customer label}), {job number} for {workspace} at {branch trade name} {branch phone} '
  || 'on {date} {time}. Staff {staff name}. Due {amount due}.'
where id = (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received');

create temp table r1 as select pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) as v;

select is((select v ->> 'text' from r1),
  format('Hi Asha Message (Patient), %s for Injection visit at %s %s on %s 10 to 11 AM. Staff %s. Due .',
         (select job_number from public.jobs where id = (select id from t where name = 'iv')),
         (select trade_name from public.branches where id = :a_branch_parent),
         (select phone from public.branches where id = :a_branch_parent),
         -- The demo company writes dates as 24/11/2026 (audit FEAT-01).
         to_char(now() at time zone 'Asia/Kolkata', 'DD/MM/YYYY'),
         (select full_name from public.staff_profiles where id = :a_reception)),
  'every placeholder is filled from the job');
select is((select v -> 'empty' from r1), '["amount due"]'::jsonb, 'empty placeholders are listed so the screen can warn');
select is((select v ->> 'number' from r1),
  regexp_replace((select phone_country_code from public.tenant_settings where tenant_id = :tenant_a), '[^0-9]', '', 'g') || '9811100851',
  'the WhatsApp number is the company country code and the customer mobile');
select is((select count(*)::int from public.message_log where job_id = (select id from t where name = 'iv') and kind = 'template'),
  1, 'opening a message is logged on the job');
select is((select created_by from public.message_log where job_id = (select id from t where name = 'iv')),
  :a_reception::uuid, 'with the person who opened it');
select is((select host(l.ip_address) from public.activity_log l where l.record_type = 'message_log'
           and l.record_id = (select id from public.message_log where job_id = (select id from t where name = 'iv'))),
  '198.51.100.40', 'and the activity log keeps the verified visitor address');

select is(pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_pd and when_used = 'job_received'))) ->> 'key',
  'template_not_found', 'a template of another workspace cannot be used on the job');
update public.message_templates set is_active = false
where id = (select id from tpl where workspace_id = :ws_iv and when_used = 'cancelled');
select is(pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'cancelled'))) ->> 'key',
  'template_not_found', 'a switched-off template cannot be used');

-- Who may message: desk staff with the customer in full; people on the job when the company shares
-- the customer's number with field staff; nobody else.
select is(pg_temp.door(:a_field1, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  'not_found', 'field staff not on the job cannot even find it');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, (select id from t where name = 'iv'), :a_field1, 'assigned');
select is(pg_temp.door(:a_field1, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  null, 'field staff on the job may message the customer when the company shares numbers');
update public.tenant_settings set is_contact_sharing_on = false where tenant_id = :tenant_a;
select is(pg_temp.door(:a_field1, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  'not_allowed', 'but not when the company keeps customer numbers from field staff');
select is(pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  null, 'desk staff still may');
update public.tenant_settings set is_contact_sharing_on = true where tenant_id = :tenant_a;
select is(pg_temp.door(:a_verifier, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  null, 'other desk staff of the branch who see customers in full may message too');
select is(pg_temp.door(:b_owner, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'job_received'))) ->> 'key',
  'not_found', 'another company''s Owner cannot message this company''s customer');

-- A job whose number is still pending has nobody to message.
update public.customers set mobile = null
where id = (select customer_id from public.jobs where id = (select id from t where name = 'pd'));
select is(pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'pd'),
  'template_id', (select id from tpl where workspace_id = :ws_pd and when_used = 'job_received'))) ->> 'key',
  'no_mobile', 'a job without a customer mobile cannot be messaged');
update public.customers set mobile = '+919811100852'
where id = (select customer_id from public.jobs where id = (select id from t where name = 'pd'));

-- ------------------------------------------------------------------ rating links
select is(pg_temp.door(:a_reception, 'send_rating_link', jsonb_build_object('job_id', (select id from t where name = 'iv'))) ->> 'key',
  'rating_not_ready', 'no rating link before the job is Completed');
select pg_temp.complete((select id from t where name = 'iv'));
select pg_temp.complete((select id from t where name = 'pd'));
update public.tenant_settings set is_rating_request_sent = false where tenant_id = :tenant_a;
select is(pg_temp.door(:a_reception, 'send_rating_link', jsonb_build_object('job_id', (select id from t where name = 'iv'))) ->> 'key',
  'ratings_off', 'no rating link when the company switched rating requests off');
update public.tenant_settings set is_rating_request_sent = true where tenant_id = :tenant_a;

create temp table l1 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'iv'))) as v;
select ok((select v ->> 'rating_token' from l1) ~ '^[A-Za-z0-9_-]{43}$', 'a 43-character random code (32 random bytes) is returned once');
select ok((select v ->> 'text' from l1) like '%{rating link}%', 'inside the Completed template, ready for the server to fill');
select is((select count(*)::int from public.rating_links
           where token_hash = extensions.digest((select v ->> 'rating_token' from l1), 'sha256')), 1,
  'only the hash of the code is kept');
select ok((select expires_at between now() + interval '6 days 23 hours' and now() + interval '7 days 1 minute'
           from public.rating_links where token_hash = extensions.digest((select v ->> 'rating_token' from l1), 'sha256')),
  'the link is valid for 7 days');
select ok((select count(*) from public.message_log where job_id = (select id from t where name = 'iv') and kind = 'template') >= 1,
  'sanity: the earlier template message is in the log');
select is((select count(*)::int from public.message_log where job_id = (select id from t where name = 'iv') and kind = 'rating_link'),
  1, 'sending the rating link is logged');

-- A second link replaces the first.
create temp table l2 as select pg_temp.door(:a_reception, 'open_template', jsonb_build_object(
  'job_id', (select id from t where name = 'iv'),
  'template_id', (select id from tpl where workspace_id = :ws_iv and when_used = 'completed_rating'))) as v;
select ok((select v ->> 'rating_token' from l2) is not null, 'the Completed template button also makes a fresh link');
select is(public.rating_page((select v ->> 'rating_token' from l1)) ->> 'state', 'replaced',
  'the replaced link no longer opens, and says a newer one was sent');

-- The public page: only the branch's trade name, the job date and the kind of star rows.
create temp table p1 as select public.rating_page((select v ->> 'rating_token' from l2)) as v;
select is((select v ->> 'state' from p1), 'open', 'the newest link opens the rating page');
select is((select array_agg(k order by k) from p1, jsonb_object_keys(v) k),
  array['job_date', 'state', 'trade_name', 'workspace_type'], 'the page gets nothing else: no name, number or address');
select is((select v ->> 'trade_name' from p1), (select trade_name from public.branches where id = :a_branch_parent),
  'it shows the branch trade name');
select is(public.rating_page('not-a-real-code-at-all-000000') ->> 'state', 'not_found', 'an unknown code shows nothing');
select is(public.rating_page('bad code!') ->> 'state', 'not_found', 'a malformed code shows nothing');

select is(public.submit_rating((select v ->> 'rating_token' from l2), 5::smallint, 5::smallint, null, 'Great') ->> 'state',
  'invalid', 'a service job needs the Service quality row');
select is(public.submit_rating((select v ->> 'rating_token' from l2), null, null, 9::smallint, null) ->> 'state',
  'invalid', 'stars are 1 to 5');
select is(public.submit_rating((select v ->> 'rating_token' from l2), null, null, 5::smallint, '  Very kind nurse  ') ->> 'state',
  'thanks', 'a customer rates the visit once');
select is((select service_stars::int from public.ratings where job_id = (select id from t where name = 'iv')), 5, 'the rating is kept');
select is((select comment from public.ratings where job_id = (select id from t where name = 'iv')), 'Very kind nurse', 'with the trimmed comment');
select is(public.submit_rating((select v ->> 'rating_token' from l2), null, null, 1::smallint, null) ->> 'state',
  'used', 'the link cannot be used twice');
select is(public.rating_page((select v ->> 'rating_token' from l2)) ->> 'state', 'used', 'and the page says so');
select is(pg_temp.door(:a_reception, 'send_rating_link', jsonb_build_object('job_id', (select id from t where name = 'iv'))) ->> 'key',
  'already_rated', 'a rated job gets no new rating link');

-- An expired link.
create temp table l3 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'pd'))) as v;
alter table public.rating_links disable trigger rating_links_freeze;
alter table public.rating_links disable trigger rating_links_row_defaults;
update public.rating_links set created_at = now() - interval '8 days', expires_at = now() - interval '1 day'
where token_hash = extensions.digest((select v ->> 'rating_token' from l3), 'sha256');
alter table public.rating_links enable trigger rating_links_freeze;
alter table public.rating_links enable trigger rating_links_row_defaults;
select is(public.rating_page((select v ->> 'rating_token' from l3)) ->> 'state', 'expired', 'a link older than 7 days does not open');
select is(public.submit_rating((select v ->> 'rating_token' from l3), 5::smallint, 5::smallint, null, null) ->> 'state',
  'expired', 'and cannot be submitted');

-- ------------------------------------------------------------------ low rating alert, Google prompt
create temp table l4 as select pg_temp.door(:a_reception, 'send_rating_link',
  jsonb_build_object('job_id', (select id from t where name = 'pd'))) as v;
select is(public.submit_rating((select v ->> 'rating_token' from l4), 5::smallint, 2::smallint, null, null) ->> 'state',
  'thanks', 'a product delivery is rated on two rows');
select is((select count(*)::int from public.notifications where event_key = 'messaging.low_rating'
           and record_id = (select id from t where name = 'pd') and recipient_staff_id = :a_manager), 1,
  'a 2-star row alerts the branch manager');

select is((pg_temp.door(:a_reception, 'open_google_review', jsonb_build_object('job_id', (select id from t where name = 'pd')))) ->> 'key',
  'google_not_earned', 'a 2-star rating does not earn the Google prompt');
select is((pg_temp.door(:a_reception, 'open_google_review', jsonb_build_object('job_id', (select id from t where name = 'iv')))) ->> 'key',
  'no_review_link', 'a 5-star rating does, but the branch has no Google review link yet');
select is(pg_temp.door(:a_manager, 'set_review_link', jsonb_build_object('branch_id', :a_branch_parent, 'link', 'http://not-secure')) ->> 'key',
  'review_link_invalid', 'the link must be https');
select is(pg_temp.door(:a_reception, 'set_review_link', jsonb_build_object('branch_id', :a_branch_parent, 'link', 'https://g.page/r/demo')) ->> 'key',
  'not_allowed', 'reception cannot set the branch''s Google review link');
select is(pg_temp.door(:a_manager, 'set_review_link', jsonb_build_object('branch_id', :a_branch_parent, 'link', 'https://g.page/r/demo')) ->> 'key',
  null, 'the branch manager can');
select is((pg_temp.door(:a_reception, 'open_google_review', jsonb_build_object('job_id', (select id from t where name = 'iv')))) ->> 'link',
  'https://g.page/r/demo', 'then the prompt opens with the branch''s link');
select is((select count(*)::int from public.message_log where job_id = (select id from t where name = 'iv') and kind = 'google_review'),
  1, 'and is logged');

-- A 4-star rating: no prompt by default; with "Any rating" it shows.
select is(app.msg_rating_prompts_google(:tenant_a, 4::smallint), false, 'a 4-star rating does not prompt by default');
select is(pg_temp.door(:a_manager, 'save_rating_settings', jsonb_build_object('settings', jsonb_build_object(
  'is_rating_request_sent', true, 'rating_visibility', 'by_role', 'google_review_prompt_after', 'any_rating'))) ->> 'key',
  'not_allowed', 'only the Owner changes the rating settings');
select is(pg_temp.door(:a_owner, 'save_rating_settings', jsonb_build_object('settings', jsonb_build_object(
  'is_rating_request_sent', true, 'rating_visibility', 'by_role', 'google_review_prompt_after', 'any_rating'))) ->> 'key',
  null, 'the Owner does');
select is(app.msg_rating_prompts_google(:tenant_a, 4::smallint), true, 'with "Any rating", a 4-star rating prompts too');

-- ------------------------------------------------------------------ who sees ratings
create function pg_temp.ratings_seen(p_user uuid) returns integer
language plpgsql as $$
declare v integer;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  select count(*) into v from public.ratings;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
select is(pg_temp.ratings_seen(:a_reception), 0, 'reception (no "View ratings") sees no ratings');
select is(pg_temp.ratings_seen(:a_manager), 3, 'the branch manager sees the ratings of the branch');
select is(pg_temp.ratings_seen(:b_owner), 1, 'another company''s Owner sees only their own');
select is(pg_temp.door(:a_owner, 'save_rating_settings', jsonb_build_object('settings', jsonb_build_object(
  'is_rating_request_sent', true, 'rating_visibility', 'by_named_users', 'google_review_prompt_after', 'five_stars',
  'viewers', jsonb_build_array(jsonb_build_object('staff_id', :a_reception, 'is_enabled', true))))) ->> 'key',
  null, 'the Owner shows ratings to named people only, and names reception');
select is(pg_temp.ratings_seen(:a_manager), 0, 'now the branch manager (not named) sees none');
select is(pg_temp.ratings_seen(:a_reception), 3, 'and reception (named) sees them');
select is(pg_temp.door(:a_owner, 'save_rating_settings', jsonb_build_object('settings', jsonb_build_object(
  'is_rating_request_sent', true, 'rating_visibility', 'by_named_users', 'google_review_prompt_after', 'five_stars',
  'viewers', jsonb_build_array(jsonb_build_object('staff_id', :b_owner, 'is_enabled', true))))) ->> 'key',
  'not_found', 'a person of another company cannot be named');

-- ------------------------------------------------------------------ push (pending lead alert)
create temp table due1 as select * from public.push_take_due(:tenant_a, 500);
select ok(exists (select 1 from due1 d join public.notifications n on n.id = d.notification_id
                  where n.event_key = 'jobs.pending_lead_waiting'),
  'a pending lead notification goes out as a push to a device that has push on');
select ok(not exists (select 1 from due1 d join public.notifications n on n.id = d.notification_id
                      where n.event_key = 'jobs.new_job'),
  '"New job in queue" stays in the bell only');
select is((select count(*)::int from public.push_take_due(:tenant_a, 500)), 0, 'each push goes out once');
select ok(not exists (select 1 from due1 d join public.notifications n on n.id = d.notification_id where n.tenant_id <> :tenant_a),
  'pushes for one company never include another''s');

-- ------------------------------------------------------------------ the job sheet's Messages panel
create function pg_temp.panel(p_user uuid, p_job uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v := public.messaging_job_panel(p_job);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
select is(pg_temp.door(:a_owner, 'save_rating_settings', jsonb_build_object('settings', jsonb_build_object(
  'is_rating_request_sent', true, 'rating_visibility', 'by_role', 'google_review_prompt_after', 'five_stars'))) ->> 'key',
  null, 'back to "by role"');
select is(pg_temp.panel(:a_manager, (select id from t where name = 'iv')) -> 'rating' ->> 'service', '5',
  'the branch manager sees the rating on the job');
select is(pg_temp.panel(:a_reception, (select id from t where name = 'iv')) -> 'rating', 'null'::jsonb,
  'reception sees that the job was rated, not the stars');
select is((pg_temp.panel(:a_reception, (select id from t where name = 'iv')) ->> 'is_rated')::boolean, true, 'is rated');
select is((pg_temp.panel(:a_reception, (select id from t where name = 'iv')) ->> 'google_prompt')::boolean, true,
  'the Google prompt shows for the 5-star job');
select is((pg_temp.panel(:a_reception, (select id from t where name = 'pd')) ->> 'google_prompt')::boolean, false,
  'and not for the 2-star job');
select ok(jsonb_array_length(pg_temp.panel(:a_reception, (select id from t where name = 'iv')) -> 'log') >= 3,
  'the panel lists what was opened on the job');
select ok(pg_temp.panel(:a_reception, (select id from t where name = 'iv'))::text !~ '9811100851',
  'the panel never carries the customer''s number');
select is(pg_temp.panel(:b_owner, (select id from t where name = 'iv')), null, 'another company gets nothing');
select is(pg_temp.panel(:a_field2, (select id from t where name = 'iv')), null, 'nor do field staff not on the job');

-- ------------------------------------------------------------------ push devices
create function pg_temp.register(p_user uuid, p_endpoint text, p_on boolean) returns text
language plpgsql as $$
declare v_hint text;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  perform public.push_register(p_endpoint, repeat('k', 40), repeat('s', 16), 'Test browser', p_on);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v_hint;
end;
$$;
select is(pg_temp.register(:a_reception, 'https://push.test.invalid/shared', true), 'ok', 'a person switches push on for this browser');
select is(pg_temp.register(:a_reception, 'http://push.test.invalid/x', true), 'value_invalid', 'only https push addresses');
select is(pg_temp.register(:b_owner, 'https://push.test.invalid/shared', true), 'ok',
  'the same browser, signed in later by someone else, switches push on for them');
select is((select array_agg(tenant_id::text || '/' || staff_id::text) from public.push_subscriptions
           where endpoint = 'https://push.test.invalid/shared'),
  array[:tenant_b::text || '/' || :b_owner::text], 'the browser now belongs to the last person only (no cross-company pushes)');
select is(pg_temp.register(:b_owner, 'https://push.test.invalid/shared', false), 'ok', 'and they can switch it off');
select is((select is_enabled from public.push_subscriptions where endpoint = 'https://push.test.invalid/shared'), false, 'off');
select public.push_subscription_gone((select id from public.push_subscriptions where endpoint = 'https://push.test.invalid/a-owner'));
select is((select is_enabled from public.push_subscriptions where endpoint = 'https://push.test.invalid/a-owner'), false,
  'a device the push service no longer knows is switched off');

select * from finish();
rollback;
