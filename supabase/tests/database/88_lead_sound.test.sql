-- Messaging: the pending lead sound settings per workspace (DL-175).
begin;
\ir _fixtures.psql

select plan(16);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
end;
$$;

select is((select is_pending_sound_on::text || ',' || pending_sound || ',' || pending_sound_volume
           from public.workspaces where id = :ws_pd),
  'true,chime,80', 'a workspace plays the Chime sound at 80% by default');
select is((select count(*)::int from public.workspaces where not is_pending_sound_on or pending_sound <> 'chime'), 0,
  'every existing workspace got the defaults');

select lives_ok(format('update public.workspaces set pending_reminder_minutes = 1 where id = %L', :ws_pd),
  'the repeat ping can be every 1 minute');
select throws_ok(format('update public.workspaces set pending_reminder_minutes = 0 where id = %L', :ws_pd),
  '23514', null, 'but not less');
select throws_ok(format('update public.workspaces set pending_sound = %L where id = %L', 'trumpet', :ws_pd),
  '23514', null, 'only a built-in sound can be chosen');
select throws_ok(format('update public.workspaces set pending_sound_volume = 5 where id = %L', :ws_pd),
  '23514', null, 'volume below 10% is refused (a silent sound would hide leads)');
select throws_ok(format('update public.workspaces set pending_sound_volume = 101 where id = %L', :ws_pd),
  '23514', null, 'volume above 100% is refused');

select is(pg_temp.try_as(:a_owner, format(
  'update public.workspaces set pending_sound = %L, pending_sound_volume = 60, is_pending_sound_on = false where id = %L',
  'siren', :ws_pd)), 'ok', 'the Owner changes the sound');
select is((select pending_sound || ',' || pending_sound_volume || ',' || is_pending_sound_on::text
           from public.workspaces where id = :ws_pd), 'siren,60,false', 'and it is saved');
select is(pg_temp.try_as(:a_field1, format('update public.workspaces set pending_sound = %L where id = %L', 'bell', :ws_pd)),
  'ok', 'field staff run the update without an error');
select is((select pending_sound from public.workspaces where id = :ws_pd), 'siren',
  'but row level security leaves the sound unchanged for field staff');
select is(pg_temp.try_as(:b_owner, format('update public.workspaces set pending_sound = %L where id = %L', 'bell', :ws_pd))
  || ',' || (select pending_sound from public.workspaces where id = :ws_pd), 'ok,siren',
  'another company cannot change it either');

-- A 1-minute repeat rings every minute even when the scheduler starts a run a little early
-- (review B2). The scheduler runs each minute with some jitter.
create function pg_temp.new_lead(p_mobile text) returns uuid
language plpgsql as $$
declare v_entry jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  perform set_config('role', 'service_role', true);
  v_entry := public.create_first_entry(jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
    'mobile', p_mobile, 'customer_name', 'Sound Test', 'order_source', 'phone', 'needs_text', 'Sound test',
    'new_address', jsonb_build_object('address_text', '8 Sound Road', 'pin_code', '682020')));
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return (v_entry -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;
create function pg_temp.run_count(p_job uuid, p_now timestamptz) returns integer
language plpgsql as $$
declare v_before integer;
begin
  select count(*) into v_before from public.notifications n
  where n.record_type = 'jobs' and n.record_id = p_job and n.event_key = 'jobs.pending_lead_reminder';
  perform app.run_pending_lead_reminders(p_now);
  return (select count(*)::int from public.notifications n
          where n.record_type = 'jobs' and n.record_id = p_job and n.event_key = 'jobs.pending_lead_reminder') - v_before;
end;
$$;
update public.workspaces set pending_reminder_minutes = 1, is_pending_reminder_on = true where id = :ws_pd;
create temp table t (id uuid);
insert into t values (pg_temp.new_lead('9811100881'));

select cmp_ok(pg_temp.run_count((select id from t), now() + interval '60 seconds'), '>', 0,
  'first reminder one minute after the lead came in');
select is(pg_temp.run_count((select id from t), now() + interval '90 seconds'), 0,
  'half a minute later: not yet');
select cmp_ok(pg_temp.run_count((select id from t), now() + interval '119.9 seconds'), '>', 0,
  'the next run, 59.9 seconds after the last, still rings (every 1 minute means every minute)');
select is(pg_temp.run_count((select id from t), now() + interval '125 seconds'), 0,
  'and not twice in the same minute');

select * from finish();
rollback;
