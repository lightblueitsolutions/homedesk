-- Standard v4.1 steps 13 and 14: audit trail (10.2, 10.3) and notifications (11).
-- DL-2920..DL-2928 and DL-2940..DL-2942, cards TC-P9M13-01..06.
-- Covers: name and device kept on new log rows (never what the caller sent), old rows unchanged,
-- branch and module filters, the per-person trail (did / done to), row level security still
-- applies, the download permission and its log row, own sign-in history only, the push switch
-- (Owner only, in-app cannot be switched off, push stops), the 90-day clean-up, two-company
-- separation.
begin;
\ir _fixtures.psql

select plan(56);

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

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:b_owner) as b_owner;
grant select on s to authenticated;
update app_auth.sessions set device_label = 'Chrome on Windows', ip_address = '198.51.100.7'
where session_id = (select owner from s);

-- ===========================================================================
-- 1. Name and device on new rows (10.2)
-- ===========================================================================

select columns_are('public', 'activity_log', array['id', 'tenant_id', 'created_at', 'created_by', 'actor_user_id',
  'actor_kind', 'action', 'record_type', 'record_id', 'branch_id', 'old_values', 'new_values', 'ip_address', 'via',
  'actor_display_name', 'user_agent', 'subject_staff_id', 'ai_app'], 'the log has the name snapshot and device columns');

-- The Owner changes a staff member's name through the staff door.
select pg_temp.login_as(:a_owner);
update app_auth.sessions set device_label = 'Chrome on Windows'
where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
select app.log_activity(:tenant_a, 'access.test_entry.created', 'staff_profiles', :a_field1, null, null, '{"x":1}');
select is((select actor_display_name from public.activity_log
           where tenant_id = :tenant_a and action = 'access.test_entry.created' order by created_at desc limit 1),
          (select full_name from public.staff_profiles where id = :a_owner),
          'a staff row keeps the actor''s name');
select is((select user_agent from public.activity_log
           where tenant_id = :tenant_a and action = 'access.test_entry.created' order by created_at desc limit 1),
          'Chrome on Windows', 'a staff row keeps the session''s device label');

-- A caller cannot write its own name or device.
insert into public.activity_log (tenant_id, actor_kind, action, record_type, actor_display_name, user_agent)
values (:tenant_a, 'system', 'access.fake_entry.created', 'staff_profiles', 'Somebody Else', 'Fake/1.0');
select is((select actor_display_name || '|' || coalesce(user_agent, '-') from public.activity_log
           where action = 'access.fake_entry.created'), null, 'a system row gets no name, whatever the caller sent');
select is((select user_agent from public.activity_log where action = 'access.fake_entry.created'), null,
          'a system row gets no device, whatever the caller sent');

-- A later rename does not change the snapshot.
update public.staff_profiles set full_name = 'Renamed Owner' where id = :a_owner;
select isnt((select actor_display_name from public.activity_log
             where tenant_id = :tenant_a and action = 'access.test_entry.created' order by created_at desc limit 1),
            'Renamed Owner', 'the name is a snapshot, not the current name');

-- Super admin rows keep the platform person's name.
select pg_temp.login_as(:super_admin);
select app.log_activity(:tenant_a, 'platform.test_entry.created', 'tenants', :tenant_a, null, null, '{}');
select is((select actor_display_name from public.activity_log where action = 'platform.test_entry.created'),
          'Test Super Admin', 'a super admin row keeps the platform person''s name');
select is((select actor_kind from public.activity_log where action = 'platform.test_entry.created'),
          'super_admin', 'it is marked as a super admin row');

-- Old rows are still never changed.
select is(pg_temp.try($$update public.activity_log set actor_display_name = 'x' where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$),
          '42501', 'the log still refuses every update');

-- ===========================================================================
-- 2. Indexes
-- ===========================================================================

select has_index('public', 'activity_log', 'activity_log_actor_idx', 'per-person index');
select has_index('public', 'activity_log', 'activity_log_branch_idx', 'per-branch index');
select has_index('public', 'activity_log', 'activity_log_subject_idx', '"done to this account" index');
select is(app.activity_subject_staff('staff_profiles', :a_field1, null, null), :a_field1::uuid,
          'a staff record is about that person');
select is(app.activity_subject_staff('staff_branches', gen_random_uuid(), jsonb_build_object('staff_id', :a_field1), null),
          :a_field1::uuid, 'a staff branch row is about its person');
select is(app.activity_subject_staff('jobs', gen_random_uuid(), jsonb_build_object('staff_id', :a_field1), null),
          null, 'an order row is not about a staff account');
select is(app.activity_subject_staff('staff_branches', gen_random_uuid(), '{"staff_id":"not-a-uuid"}', null),
          null, 'a bad value is ignored');

-- ===========================================================================
-- 3. Filters and the per-person trail (10.3)
-- ===========================================================================

-- Rows in each branch and about a person, written as the Owner.
select pg_temp.login_as(:a_owner);
select app.log_activity(:tenant_a, 'jobs.test_parent.created', 'jobs', gen_random_uuid(), :a_branch_parent, null, '{}');
select app.log_activity(:tenant_a, 'money.test_child.created', 'payments', gen_random_uuid(), :a_branch_child, null, '{}');
select app.log_activity(:tenant_a, 'access.test_about.updated', 'staff_branches', gen_random_uuid(), :a_branch_parent,
                        null, jsonb_build_object('staff_id', :a_field2));
select pg_temp.login_as(:a_field2);
select app.log_activity(:tenant_a, 'jobs.test_by_field.updated', 'jobs', gen_random_uuid(), :a_branch_parent, null, '{}');

select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*)::int from public.activity_log_page(p_branch_id => :a_branch_child, p_limit => 200) p
           where p.branch_id is distinct from :a_branch_child), 0, 'the branch filter keeps one branch');
select ok((select count(*) from public.activity_log_page(p_branch_id => :a_branch_child, p_limit => 200) p
           where p.action = 'money.test_child.created') = 1, 'and finds its row');
select is((select count(*)::int from public.activity_log_page(p_module => 'money', p_limit => 200) p
           where split_part(p.action, '.', 1) <> 'money'), 0, 'the module filter keeps one module');
select is((select count(*)::int from public.activity_log_page(p_module => 'Bad Module!')), 0,
          'a malformed module filter returns nothing');
select set_eq($$select p.action from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 200) p
                where p.action like '%test%'$$,
              array['access.test_about.updated', 'jobs.test_by_field.updated'],
              'the per-person trail has what they did and what was done to their account');
select ok((select count(*) from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 200) p
           where p.action = 'jobs.test_parent.created') = 0, 'and nothing else');
select is((select count(*)::int from (select id from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 200)) x),
          (select count(distinct id)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 200)),
          'a row in both halves shows once');
select is((select count(*)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007',
                                                               p_action => 'zzz')), 0,
          'the per-person trail applies the other filters too');
select is((select count(*)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007',
                                                               p_module => 'jobs', p_limit => 200) p
           where p.action like '%test%'), 1, 'and the area filter');
select is((select count(*)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 1)), 1,
          'the per-person page size is respected');
select ok((select x.created_at >= y.created_at
           from (select created_at, id from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007', p_limit => 1)) x,
                public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007',
                                         p_before => x.created_at, p_before_id => x.id, p_limit => 1) y),
          'the per-person trail pages to older rows');
create temp table plan_lines (line text);
grant insert, select on plan_lines to authenticated;
do $$
declare r record;
begin
  for r in explain select l.id from public.activity_log l
           where l.tenant_id = 'd1000000-0000-4000-8000-000000000000'
             and l.subject_staff_id = 'd1c00000-0000-4000-8000-000000000007'
           order by l.created_at desc, l.id desc limit 50 loop
    insert into plan_lines values (r."QUERY PLAN");
  end loop;
end;
$$;
select ok(exists (select 1 from plan_lines where line like '%activity_log_subject_idx%'),
          'as a signed-in person the per-person trail uses its index (review B1)');
select is((select count(*)::int from public.activity_log_page(p_limit => 200) p where p.tenant_id <> :tenant_a), 0,
          'the Owner never sees another company''s rows');
reset role;

-- A person without the log permission sees nothing, even in the per-person trail.
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000003')), 0,
          'no log permission: the per-person trail is empty');
reset role;

-- Company B's Owner never sees A's person.
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is((select count(*)::int from public.activity_log_page(p_about_staff_id => 'd1c00000-0000-4000-8000-000000000007')), 0,
          'another company cannot read this person''s trail');
reset role;

-- ===========================================================================
-- 4. Download: permission and log row
-- ===========================================================================

select is(pg_temp.try(format('select public.activity_export_begin(%L, %L, %L)', (select owner from s), '198.51.100.9',
          '{"branch":"x","module":"jobs","junk":{"a":1}}')), 'ok', 'the Owner may download');
select is((select new_values -> 'filters' from public.activity_log where action = 'access.activity_log.exported'
           and tenant_id = :tenant_a order by created_at desc limit 1),
          '{"branch":"x","module":"jobs"}'::jsonb, 'the download is logged with its filters (only known ones)');
select is((select host(ip_address) from public.activity_log where action = 'access.activity_log.exported'
           and tenant_id = :tenant_a order by created_at desc limit 1), '198.51.100.9', 'with the visitor address');
select is(pg_temp.try(format('select public.activity_export_begin(%L, null, %L)', (select manager from s), '{}')),
          'not_allowed', 'a branch manager without the download permission may not download');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, sp.role_id, 'access.export_activity_log', 'full' from public.staff_profiles sp where sp.id = :a_reception;
select is(pg_temp.try(format('select public.activity_export_begin(%L, null, %L)', (select reception from s), '{}')),
          'not_allowed', 'the download permission alone (without the log permission) is not enough');
select is(pg_temp.try(format('select public.activity_export_begin(%L, null, %L)', gen_random_uuid(), '{}')),
          '42501', 'no live session: refused');
select is(has_function_privilege('authenticated', 'public.activity_export_begin(uuid, inet, jsonb)', 'execute'), false,
          'only the server can start a download');

-- ===========================================================================
-- 5. Own sign-in history
-- ===========================================================================

select pg_temp.login_as(:a_manager);
set local role authenticated;
select ok((select count(*) from public.my_sign_ins()) >= 1, 'a person sees their own sign-ins');
select is((select count(*)::int from public.my_sign_ins() m where m.is_current), 1, 'one of them is this session');
select is((select count(*)::int from public.my_sign_ins() m where m.device_label = 'Chrome on Windows'), 0,
          'never another person''s sign-ins');
reset role;
select set_config('request.jwt.claims', '', true);
select is((select count(*)::int from public.my_sign_ins()), 0, 'no session: nothing');

-- ===========================================================================
-- 6. Notification channels and clean-up (11)
-- ===========================================================================

select is(pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', (select manager from s),
          'save_channels', '{"push":false}')), 'not_allowed', 'only the Owner switches channels');
select is(pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', (select owner from s),
          'save_channels', '{"push":true,"in_app":false}')), 'in_app_always_on', 'in-app cannot be switched off');
select is(pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', (select owner from s),
          'save_channels', '{"push":"no"}')), 'value_invalid', 'a malformed switch is refused');

-- Push due for both companies; A switches push off.
select app.notify(:tenant_a, :a_owner, 'jobs.pending_lead_waiting', '{}', null, null, '/');
select app.notify(:tenant_b, :b_owner, 'jobs.pending_lead_waiting', '{}', null, null, '/');
select is(pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', (select owner from s),
          'save_channels', '{"push":false}')), 'ok', 'the Owner switches browser push off');
select is((select is_push_notifications_on from public.tenant_settings where tenant_id = :tenant_b), true,
          'the other company keeps push on');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_a and pushed_at is null), 0,
          'alerts waiting when push is switched off are never pushed later');
select app.notify(:tenant_a, :a_owner, 'jobs.pending_lead_waiting', '{}', null, null, '/');
select is((select count(*)::int from public.push_take_due(null, 1000) d
           join public.push_subscriptions ps on ps.id = d.subscription_id where ps.tenant_id = :tenant_a), 0,
          'no push goes to a company that switched it off');
select ok((select count(*) from public.notifications where tenant_id = :tenant_b and pushed_at is not null) >= 1,
          'the other company''s pushes still go');
select is(pg_temp.try(format('select public.messaging_action(%L, null, %L, %L)', (select owner from s),
          'save_channels', '{"push":true}')), 'ok', 'the Owner switches push back on');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_a and pushed_at is null), 0,
          'alerts made while push was off are not sent in a burst later (review S3)');

-- 90-day clean-up.
create temp table n_before as select count(*)::int as n from public.notifications;
select is(app.run_notification_cleanup(now() + interval '89 days'), 0, 'notifications younger than 90 days stay');
select is(app.run_notification_cleanup(now() + interval '91 days'), (select n from n_before),
          'notifications older than 90 days are removed');
select is((select count(*)::int from public.notifications), 0, 'none remain');
select is((select count(*)::int from cron.job where jobname = 'homedesk-notification-cleanup'
           and command = 'select app.run_notification_cleanup()'), 1, 'the clean-up runs daily');

select * from finish();
rollback;
