-- Phase 3 step 13: announcements (Phase 3 section 11). Decisions DL-966 to DL-972.
-- Covers: who may send (Owner and roles with the key; a branch manager only to their own branches),
-- the checks on what is sent, who it is addressed to (branches, roles, both), bell notices (once, never
-- to the sender), scheduled ones released once at their start time, read and "I have read this"
-- receipts (once, only for people it is addressed to, only until taken down), taking one down, what
-- each person may follow, and two-company separation. Nothing here writes a table directly: the
-- tables take no direct writes.
begin;
\ir _fixtures.psql

select plan(83);

-- 'ok', or the rule key (HINT), else the error code.
create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- A signed-in person's live session id (the server passes it to the door).
create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- The door as the server calls it: 'ok' or the rule key.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_s uuid := pg_temp.session_of(p_user);
begin
  perform public.announcements_action(v_s, '198.51.100.70'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- The door's answer (the data part).
create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_s uuid := pg_temp.session_of(p_user);
begin
  return (public.announcements_action(v_s, '198.51.100.70'::inet, p_action, p_args)) -> 'data';
end;
$$;

-- Sends a plain announcement as a user. Arguments after the title: branches, roles, must
-- acknowledge, start, end (local date-times as the screen sends them).
create function pg_temp.send(p_user uuid, p_title text, p_branches uuid[] default '{}', p_roles uuid[] default '{}',
                             p_ack boolean default false, p_from text default null, p_until text default null) returns jsonb
language plpgsql as $$
begin
  return pg_temp.door_data(p_user, 'send', jsonb_build_object(
    'title', p_title, 'message', 'Please read: ' || p_title, 'branch_ids', to_jsonb(p_branches), 'role_ids', to_jsonb(p_roles),
    'must_acknowledge', p_ack, 'show_from', p_from, 'show_until', p_until));
end;
$$;

-- A read as a signed-in user: the JSON a read function gives.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- Does a user's list (announcements_for_me) hold an announcement with this title?
create function pg_temp.sees(p_user uuid, p_title text) returns boolean
language sql as $$
  select exists (select 1 from jsonb_array_elements(pg_temp.read_as(p_user, 'select public.announcements_for_me()')) x
                 where x ->> 'title' = p_title)
$$;

create function pg_temp.id_of(p_title text) returns uuid
language sql as $$ select id from public.announcements where title = p_title and tenant_id = 'd1000000-0000-4000-8000-000000000000' $$;

create function pg_temp.bells(p_title text) returns bigint
language sql as $$
  select count(*) from public.notifications n
  where n.event_key = 'messaging.announcement' and n.record_id = pg_temp.id_of(p_title)
$$;

create function pg_temp.bell_for(p_title text, p_staff uuid) returns boolean
language sql as $$
  select exists (select 1 from public.notifications n
                 where n.event_key = 'messaging.announcement' and n.record_id = pg_temp.id_of(p_title) and n.recipient_staff_id = p_staff)
$$;

\set a_field_role '(select id from public.roles where tenant_id = ''d1000000-0000-4000-8000-000000000000'' and base_key = ''field_staff'' and is_built_in)'
\set b_role '(select id from public.roles where tenant_id = ''e2000000-0000-4000-8000-000000000000'' limit 1)'

-- ---------------------------------------------------------------------------
-- Who may send
-- ---------------------------------------------------------------------------

select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Owner to all') $$, :a_owner)), 'ok', 'the Owner can send an announcement');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Field tries') $$, :a_field1)), 'not_allowed', 'field staff cannot send');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Reception tries') $$, :a_reception)), 'not_allowed', 'a role without the key cannot send');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Cashier tries') $$, :a_cashier)), 'not_allowed', 'a cashier cannot send');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Manager no branch') $$, :a_manager)), 'branch_not_allowed',
          'a branch manager must pick branches');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Manager own branch', array[%L::uuid]) $$, :a_manager, :a_branch_parent)), 'ok',
          'a branch manager can send to their own branch');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Manager child branch', array[%L::uuid]) $$, :a_manager, :a_branch_child)), 'ok',
          'a branch manager can send to a child of the branch they manage');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Manager other company', array[%L::uuid]) $$, :a_manager, :b_branch)),
          'audience_invalid', 'a branch cannot be of another company');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Owner other role', '{}'::uuid[], array[%L::uuid]) $$, :a_owner, :b_role)),
          'audience_invalid', 'a role cannot be of another company');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Owner other branch', array[%L::uuid]) $$, :a_owner, :b_branch)),
          'audience_invalid', 'the Owner cannot address another company''s branch either');

-- ---------------------------------------------------------------------------
-- What is sent is checked
-- ---------------------------------------------------------------------------

select is(pg_temp.try(format($$ select pg_temp.door_data(%L, 'send', '{"title":"  ","message":"x","must_acknowledge":false}') $$, :a_owner)),
          'value_invalid', 'a blank title is refused');
select is(pg_temp.try(format($$ select pg_temp.door_data(%L, 'send', '{"title":"x","message":"","must_acknowledge":false}') $$, :a_owner)),
          'value_invalid', 'a blank message is refused');
select is(pg_temp.try(format($$ select pg_temp.door_data(%L, 'send', jsonb_build_object('title', repeat('x', 121), 'message', 'x', 'must_acknowledge', false)) $$, :a_owner)),
          'value_invalid', 'a title over 120 characters is refused');
select is(pg_temp.try(format($$ select pg_temp.door_data(%L, 'send', '{"title":"x","message":"x"}') $$, :a_owner)),
          'value_invalid', 'must acknowledge must be on or off');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Bad dates', '{}', '{}', false, '2099-01-02T10:00', '2099-01-01T10:00') $$, :a_owner)),
          'dates_invalid', 'the end must come after the start');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Ended', '{}', '{}', false, '2020-01-01T10:00', '2020-01-02T10:00') $$, :a_owner)),
          'dates_invalid', 'an announcement that has already ended is refused');
select is(pg_temp.try(format($$ select pg_temp.send(%L, 'Bad text', '{}', '{}', false, 'tomorrow', null) $$, :a_owner)),
          'dates_invalid', 'a date that is not a date is refused');
select is(pg_temp.try(format($$ select pg_temp.door_data(%L, 'send', '{"title":"x","message":"x","must_acknowledge":false,"branch_ids":"all"}') $$, :a_owner)),
          'value_invalid', 'a branch list that is not a list is refused');
select is(pg_temp.door(:a_owner, 'nonsense', '{}'), 'value_invalid', 'an unknown action is refused');
select is(pg_temp.door(:a_owner, 'read', '{"announcement_id":"not-an-id"}'), 'value_invalid', 'an id that is not an id is refused');

-- ---------------------------------------------------------------------------
-- Who it is addressed to, and the bell
-- ---------------------------------------------------------------------------

select is((select show_until - show_from from public.announcements where title = 'Owner to all'), interval '7 days',
          'with no dates it shows for 7 days from now');
select is(pg_temp.bells('Owner to all'),
          (select count(*) from public.staff_profiles where tenant_id = :tenant_a and status = 'active' and id <> :a_owner),
          'an announcement to everyone puts a bell notice with everyone except its sender');
select ok(not pg_temp.bell_for('Owner to all', :a_owner), 'the sender gets no bell notice of their own announcement');

select pg_temp.send(:a_owner, 'To child branch', array[:a_branch_child::uuid]);
select ok(pg_temp.bell_for('To child branch', :a_field1), 'the child branch announcement reaches staff assigned there');
select ok(pg_temp.bell_for('To child branch', :a_manager), 'it reaches the manager of the parent branch');
select ok(not pg_temp.bell_for('To child branch', :a_reception), 'it does not reach staff of the parent branch only');
select ok(not pg_temp.bell_for('To child branch', :a_cashier), 'it does not reach a cashier of the parent branch only');

select pg_temp.send(:a_owner, 'To field role', '{}'::uuid[], array[:a_field_role::uuid]);
select is(pg_temp.bells('To field role'), 1::bigint, 'an announcement to one role reaches only people of that role');
select ok(pg_temp.bell_for('To field role', :a_field1), '... field staff');

select pg_temp.send(:a_owner, 'Branch and role', array[:a_branch_parent::uuid], array[:a_field_role::uuid]);
select is(pg_temp.bells('Branch and role'), 1::bigint, 'branch and role must both match');

select is((select count(*) from public.notifications n where n.record_id = pg_temp.id_of('To child branch')
           and n.link_path = '/announcements' and n.record_type = 'announcements'), pg_temp.bells('To child branch'),
          'the bell notice opens the announcements page');

select ok(pg_temp.sees(:a_field1, 'Owner to all'), 'field staff see an announcement to everyone');
select ok(pg_temp.sees(:a_field1, 'To child branch'), '... and one to their branch');
select ok(not pg_temp.sees(:a_reception, 'To child branch'), 'staff of another branch do not see it');
select ok(not pg_temp.sees(:b_owner, 'Owner to all'), 'another company never sees it');
select ok(not pg_temp.sees(:a_cashier, 'To field role'), 'a role that was not addressed does not see it');

-- A second tap on Send is the same announcement.
select is(pg_temp.send(:a_owner, 'Owner to all') ->> 'repeat', 'true', 'a second tap on Send finds the first one');
select is((select count(*)::int from public.announcements where title = 'Owner to all'), 1, '... and makes no second announcement');
select is(pg_temp.bells('Owner to all'),
          (select count(*) from public.staff_profiles where tenant_id = :tenant_a and status = 'active' and id <> :a_owner),
          '... and no second set of bell notices');

-- ---------------------------------------------------------------------------
-- Read and "I have read this"
-- ---------------------------------------------------------------------------

select is(pg_temp.door(:a_field1, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'ok', 'a plain read is kept');
select is(pg_temp.door(:a_field1, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'ok', 'a second read changes nothing');
select is((select count(*)::int from public.announcement_reads where announcement_id = pg_temp.id_of('Owner to all') and staff_id = :a_field1), 1,
          '... one receipt');
select is(pg_temp.door(:a_reception, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('To child branch'))), 'not_found',
          'someone it was not addressed to cannot read it');
select is(pg_temp.door(:b_owner, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'not_found',
          'another company cannot read it');

select pg_temp.send(:a_owner, 'Must acknowledge', '{}', '{}', true);
select is(pg_temp.door(:a_field1, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('Must acknowledge'))), 'ok',
          'a plain read of one that must be acknowledged is ignored');
select is((select count(*)::int from public.announcement_reads where announcement_id = pg_temp.id_of('Must acknowledge')), 0, '... no receipt');
select is(pg_temp.door(:a_field1, 'acknowledge', jsonb_build_object('announcement_id', pg_temp.id_of('Must acknowledge'))), 'ok', '"I have read this" is kept');
select is((select is_acknowledged from public.announcement_reads where announcement_id = pg_temp.id_of('Must acknowledge') and staff_id = :a_field1),
          true, '... as an acknowledgement');
select is((select (x ->> 'is_acknowledged')::boolean from jsonb_array_elements(pg_temp.read_as(:a_field1, 'select public.announcements_for_me()')) x
           where x ->> 'title' = 'Must acknowledge'), true, 'the list shows the person''s own acknowledgement');

-- ---------------------------------------------------------------------------
-- Scheduled announcements, and taking one down
-- ---------------------------------------------------------------------------

select pg_temp.send(:a_owner, 'Later one', '{}', '{}', false, to_char(now() + interval '2 days', 'YYYY-MM-DD"T"HH24:MI'), null);
select is(pg_temp.bells('Later one'), 0::bigint, 'one that starts later has no bell notice yet');
select ok(not pg_temp.sees(:a_field1, 'Later one'), '... and does not show yet');
-- (The fixture's own announcement has no bell notices yet: release it first.)
select cmp_ok(public.announcements_release_due(:tenant_a), '>=', 0, 'the release check runs');
select is(public.announcements_release_due(:tenant_a), 0, 'before its start nothing is released');
update public.announcements set show_from = now() - interval '1 minute', show_until = now() + interval '1 day' where id = pg_temp.id_of('Later one');
select cmp_ok(public.announcements_release_due(:tenant_a), '>', 0, 'at its start time the bell notices are released');
select is(public.announcements_release_due(:tenant_a), 0, '... and never a second time');
select ok(pg_temp.sees(:a_field1, 'Later one'), '... and it shows');

select is(pg_temp.door(:a_reception, 'withdraw', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'not_allowed',
          'someone who did not send it cannot take it down');
select is(pg_temp.door(:b_owner, 'withdraw', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'not_found',
          'another company cannot take it down');
select is(pg_temp.door(:a_manager, 'withdraw', jsonb_build_object('announcement_id', pg_temp.id_of('Owner to all'))), 'not_allowed',
          'a manager cannot take down the Owner''s announcement');
select is(pg_temp.door(:a_manager, 'withdraw', jsonb_build_object('announcement_id', pg_temp.id_of('Manager own branch'))), 'ok', 'its sender can take it down');
select is(pg_temp.door(:a_owner, 'withdraw', jsonb_build_object('announcement_id', pg_temp.id_of('Manager child branch'))), 'ok', 'the Owner can take down anyone''s');
select ok(not pg_temp.sees(:a_field1, 'Manager own branch'), 'a taken down announcement no longer shows');
select is(pg_temp.door(:a_field1, 'read', jsonb_build_object('announcement_id', pg_temp.id_of('Manager own branch'))), 'not_found',
          'and cannot be read any more');

-- ---------------------------------------------------------------------------
-- What each person may follow
-- ---------------------------------------------------------------------------

create function pg_temp.sent_titles(p_user uuid) returns text[]
language sql as $$
  select coalesce(array_agg(x ->> 'title' order by x ->> 'title'), '{}')
  from jsonb_array_elements(pg_temp.read_as(p_user, 'select public.announcements_sent()')) x
$$;

select ok('Owner to all' = any (pg_temp.sent_titles(:a_owner)), 'the sender follows their announcement');
select ok('Owner to all' = any (pg_temp.sent_titles(:a_manager)), 'anyone who may send follows the company''s announcements');
select is(pg_temp.sent_titles(:a_reception), '{}'::text[], 'someone who may not send and sent none follows nothing');
select is(pg_temp.sent_titles(:a_field1), '{}'::text[], 'field staff follow nothing');
select ok(not ('Owner to all' = any (pg_temp.sent_titles(:b_owner))), 'another company follows none of them');
select is((select (x ->> 'recipients')::int from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.announcements_sent()')) x where x ->> 'title' = 'Owner to all'),
          (select count(*)::int from public.staff_profiles where tenant_id = :tenant_a and status = 'active' and id <> :a_owner),
          'the count of people it is addressed to leaves out the sender');
select is((select x ->> 'state' from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.announcements_sent()')) x where x ->> 'title' = 'Manager own branch'),
          'withdrawn', 'a taken down announcement says so');

select is(jsonb_array_length(pg_temp.read_as(:a_owner, format('select public.announcements_readers(%L)', pg_temp.id_of('Owner to all')) ) -> 'readers'),
          (select count(*)::int from public.staff_profiles where tenant_id = :tenant_a and status = 'active' and id <> :a_owner),
          'the sender sees every person it is addressed to');
select is((select x ->> 'read_at' is not null from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.announcements_readers(%L)', pg_temp.id_of('Owner to all'))) -> 'readers') x
           where x ->> 'name' = 'Demo Field One'), true, '... with the time each one read it');
select is((select count(*)::int from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.announcements_readers(%L)', pg_temp.id_of('Owner to all'))) -> 'readers') x
           where x ->> 'read_at' is null), (select count(*)::int from public.staff_profiles where tenant_id = :tenant_a and status = 'active' and id <> :a_owner) - 1,
          '... and who has not');
select is(pg_temp.read_as(:a_reception, format('select public.announcements_readers(%L)', pg_temp.id_of('Owner to all'))), null,
          'someone else gets no read list');
select is(pg_temp.read_as(:b_owner, format('select public.announcements_readers(%L)', pg_temp.id_of('Owner to all'))), null,
          'another company gets no read list');

select is(pg_temp.read_as(:a_owner, 'select public.announcements_audience()') ->> 'all_branches', 'true', 'the Owner may address every branch');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, 'select public.announcements_audience()') -> 'branches'), 2,
          'a branch manager may address the branch they manage and its child');
select is(pg_temp.read_as(:a_reception, 'select public.announcements_audience()'), null, 'someone who may not send gets no audience');

-- ---------------------------------------------------------------------------
-- The tables and the door take no direct calls
-- ---------------------------------------------------------------------------

create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

select is(pg_temp.err_as(:a_owner, format($$ insert into public.announcements (tenant_id, title, message, show_from, show_until)
          values (%L, 'Direct', 'x', now(), now() + interval '1 day') $$, :tenant_a)), '42501', 'a signed-in Owner cannot insert an announcement directly');
select is(pg_temp.err_as(:a_owner, $$ update public.announcements set title = 'Changed' $$), '42501', 'nor change one');
select is(pg_temp.err_as(:a_field1, format($$ insert into public.announcement_reads (tenant_id, announcement_id, staff_id)
          values (%L, %L, %L) $$, :tenant_a, pg_temp.id_of('To field role'), :a_field1)), '42501', 'nor write a receipt');
select is(pg_temp.err_as(:a_owner, format($$ select public.announcements_action(%L, null, 'read', '{}') $$, gen_random_uuid())), '42501',
          'a signed-in person cannot call the door themselves');
select is(pg_temp.err_as(:a_owner, format($$ select public.announcements_release_due(%L) $$, :tenant_a)), '42501',
          'nor release the bell notices');

select * from finish();
rollback;
