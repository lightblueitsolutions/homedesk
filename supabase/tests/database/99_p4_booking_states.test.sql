-- Phase 4 follow-up for the booking link (PR 71 landed before Phase 4): a paused company's booking
-- link answers not_found like a wrong code (DL-1521), and appointment slots follow the Appointments
-- add-on (DL-1517). Read-only companies keep their link.
begin;
\ir _fixtures.psql

select plan(11);

create temp table ta as select :tenant_a::uuid as id;
-- The fixture link's branch and first workspace, taken before the link is saved with every workspace.
create temp table k as
select l.branch_id, l.workspace_ids[1] as ws_id from public.booking_links l where l.tenant_id = :tenant_a limit 1;
grant select on ta, k to authenticated;

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- The Super admin's door, as the server calls it.
create function pg_temp.act(p_action text, p_tenant uuid, p_values jsonb default '{}') returns jsonb
language plpgsql as $$
begin
  reset role;
  perform pg_temp.login_as('5a000000-0000-4000-8000-000000000001');
  return public.platform_tenant_action(pg_temp.sid(), '10.1.1.1', p_action, p_tenant, p_values);
end;
$$;

-- The company's own booking door, as the server calls it.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  reset role;
  perform pg_temp.login_as(p_user);
  perform public.booking_action(pg_temp.sid(), '198.51.100.90'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end;
end;
$$;

create function pg_temp.page() returns text language sql as $$
  select public.booking_page((select l.link_code from public.booking_links l where l.tenant_id = (select id from pg_temp.ta) limit 1),
                             '203.0.113.150') ->> 'state' $$;

create function pg_temp.slots_on() returns boolean language sql as $$
  select (app.booking_slot_settings((select id from pg_temp.ta), k.branch_id, k.ws_id)).id is not null from pg_temp.k $$;

create function pg_temp.link_open() returns boolean language sql as $$
  select app.booking_link_open(l) from public.booking_links l where l.tenant_id = (select id from pg_temp.ta) limit 1 $$;

-- Setup: tenant A's link and slots switched on by its Owner.
create temp table setup as
select pg_temp.door(:a_owner, 'save_company', '{"booking_link_on": true, "appointments_on": true}') as r
union all
select pg_temp.door(:a_owner, 'save_link', jsonb_build_object('branch_id', (select branch_id from k), 'is_on', true,
       'workspace_ids', '[]'::jsonb, 'booking_ahead_days', 14, 'daily_limit_per_mobile', 3))
union all
select pg_temp.door(:a_owner, 'save_appointments', jsonb_build_object('branch_id', (select branch_id from k),
       'workspace_id', (select ws_id from k), 'is_slots_on', true, 'slot_minutes', 60, 'jobs_per_slot', 1,
       'booking_ahead_days', 7));
reset role;
select set_config('request.jwt.claims', '', true);

select is((select array_agg(r) from setup), array['ok', 'ok', 'ok'], 'the Owner switches the link and slots on');
select is(pg_temp.page(), 'open', 'an Active company''s booking link is open');
select ok(pg_temp.slots_on(), 'with the Appointments add-on on, its slot settings are live');

-- Appointments add-on off: no slots, the link itself stays.
select is(pg_temp.act('set_appointments', :tenant_a, '{"on": false}') ->> 'outcome', 'ok', 'the add-on is switched off');
reset role;
select set_config('request.jwt.claims', '', true);
select ok(not pg_temp.slots_on(), 'without the Appointments add-on there are no slots, whatever the company setting says');
select is(pg_temp.page(), 'open', 'the booking link itself does not need the add-on');
select pg_temp.act('set_appointments', :tenant_a, '{"on": true}');

-- Read-only keeps the link; a paused company answers not_found, like a wrong code.
select is(pg_temp.act('set_state', :tenant_a, '{"status": "read_only", "reason": "Not paid"}') ->> 'outcome', 'ok', 'read-only');
reset role;
select set_config('request.jwt.claims', '', true);
select is(pg_temp.page(), 'open', 'a read-only company keeps its booking link (DL-1521)');
select pg_temp.act('set_state', :tenant_a, '{"status": "suspended", "reason": "Not paid"}');
reset role;
select set_config('request.jwt.claims', '', true);
select is(pg_temp.page(), 'not_found', 'a suspended company''s booking link answers not_found, the same as a wrong code');
select ok(not pg_temp.link_open(), 'and sessions opened before the pause stop working (the link is not open)');
select is((select count(*)::int from booking_private.events e
           where e.kind = 'miss' and e.ip_address = app.booking_ip_key('203.0.113.150'::inet)), 0,
          'a paused company''s right code is not counted as a wrong guess');

select * from finish();
rollback;
