-- Messaging: the pending lead sound settings per workspace (DL-170).
begin;
\ir _fixtures.psql

select plan(12);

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

select * from finish();
rollback;
