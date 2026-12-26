-- Mobile sign-in is switched on only when every number belongs to one person (DL-5256, TC-P22M4-17).
-- Covers: a number used for sign-in at another company, a number two people of the company share, both at once;
-- who counts (deactivated people, companies that have it off); what the list shows; who may ask; switching off;
-- a direct write past the switch; and that the switch and a save of a number wait for each other.
begin;
\ir _fixtures.psql

select plan(31);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- The switch as the server runs it: the answer, or the refusal key.
create function pg_temp.switch(p_user uuid, p_on boolean) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  return public.sign_in_action(pg_temp.sid(), '198.51.100.55'::inet, 'mobile_sign_in', jsonb_build_object('on', p_on));
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return to_jsonb(coalesce(nullif(v_hint, ''), v_state || ' ' || sqlerrm));
end;
$$;
-- The switch and a save that brings a number into use wait for each other: one holds the lock alone, the
-- other shares it. Each is asked in a transaction part of its own, so no earlier lock counts.
create function pg_temp.lock_mode() returns text language sql as $$
  select string_agg(l.mode, ', ' order by l.mode) from pg_locks l
  where l.locktype = 'advisory' and l.pid = pg_backend_pid() and l.objsubid = 1
    and ((l.classid::bigint << 32) | l.objid::bigint) = hashtextextended('homedesk.mobile_sign_in', 0) $$;
create function pg_temp.lock_after(p_do text) returns text
language plpgsql as $$
declare v_mode text;
begin
  begin
    execute p_do;
    v_mode := pg_temp.lock_mode();
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then
    return coalesce(v_mode, 'none');
  end;
end;
$$;
select is(pg_temp.lock_mode(), null, 'nobody holds the lock before');
select is(pg_temp.lock_after(format('select pg_temp.switch(%L, true)', :a_owner)), 'ExclusiveLock', 'the switch holds it alone');
select is(pg_temp.lock_after(format('select pg_temp.switch(%L, false)', :a_owner)), 'ExclusiveLock', 'also when it goes off');
select is(pg_temp.lock_after(format('update public.staff_profiles set mobile = %L where id = %L', '+919822200999', :a_reception)), 'ShareLock', 'a new number shares it');
select is(pg_temp.lock_after(format('update public.staff_profiles set full_name = %L where id = %L', 'Demo Name', :a_reception)), 'none', 'a save that leaves the number alone does not wait');

create function pg_temp.listed(p jsonb) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(x ->> 'id', x ->> 'why'), '{}') from jsonb_array_elements(p -> 'must_change') x $$;
create function pg_temp.is_on(p_tenant uuid) returns boolean language sql as $$
  select is_mobile_sign_in_on from public.tenant_settings where tenant_id = p_tenant $$;
create function pg_temp.logged() returns integer language sql as $$
  select count(*)::int from public.activity_log where action = 'access.sign_in_rules.updated' $$;

-- A clean start: every person of both companies has a number of their own.
update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id in (:tenant_a, :tenant_b);
with n as (select id, row_number() over (order by id) as i from public.staff_profiles)
update public.staff_profiles s set mobile = '+9198222' || lpad(n.i::text, 5, '0') from n where n.id = s.id;
update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id = :tenant_b;

select is(pg_temp.switch(:a_owner, true), '{"is_mobile_sign_in_on": true}'::jsonb, 'with a number each, it goes on');
select ok(pg_temp.is_on(:tenant_a), 'and is on');
select is(pg_temp.switch(:a_owner, false), '{"is_mobile_sign_in_on": false}'::jsonb, 'it goes off');

-- A number that signs somebody in at another company.
update public.staff_profiles set mobile = '+919822200901' where id in (:b_field, :a_reception);
create temp table before_log as select pg_temp.logged() as n;
create temp table refused as select pg_temp.switch(:a_owner, true) as r;
select is((select r -> 'is_mobile_sign_in_on' from refused), 'false'::jsonb, 'with a number used elsewhere, it stays off');
select ok(not pg_temp.is_on(:tenant_a), 'and nothing is saved');
select is(pg_temp.logged(), (select n from before_log), 'nor written in the audit trail as a change');
select is((select pg_temp.listed(r) from refused), jsonb_build_object(:a_reception, 'used'), 'the list has the company''s own person only');
select is((select r -> 'must_change' -> 0 from refused),
  (select jsonb_build_object('id', id, 'name', full_name, 'mobile', mobile, 'why', 'used') from public.staff_profiles where id = :a_reception),
  'with name, number and reason, and nothing about the other company');
select is(app.auth_find_staff('+919822200901'), :b_field::uuid, 'the person of the other company still signs in with it');

-- Two people of the company share a number.
update public.staff_profiles set mobile = '+919822200902' where id in (:a_field1, :a_manager);
select is(pg_temp.listed(pg_temp.switch(:a_owner, true)),
  jsonb_build_object(:a_reception, 'used', :a_field1, 'twice', :a_manager, 'twice'), 'both people of a shared number are listed too');
update public.staff_profiles set mobile = '+919822200901' where id = :a_field1;
select is(pg_temp.listed(pg_temp.switch(:a_owner, true)),
  jsonb_build_object(:a_reception, 'used', :a_field1, 'used'), 'a number both shared and used elsewhere: nobody here can keep it');

-- Who counts: people who can sign in, at companies that have it on.
update public.staff_profiles set status = 'disabled', disabled_at = now(), disabled_reason = 'Left' where id = :a_field1;
select is(pg_temp.listed(pg_temp.switch(:a_owner, true)), jsonb_build_object(:a_reception, 'used'), 'a deactivated person of the company is not listed');
update public.staff_profiles set status = 'suspended', suspended_at = now(), suspended_reason = 'On leave' where id = :a_reception;
select is(pg_temp.listed(pg_temp.switch(:a_owner, true)), jsonb_build_object(:a_reception, 'used'), 'a suspended person is: they can come back');
update public.staff_profiles set status = 'active', suspended_at = null, suspended_reason = null where id = :a_reception;
update public.staff_profiles set status = 'disabled', disabled_at = now(), disabled_reason = 'Left' where id = :b_field;
select is(pg_temp.switch(:a_owner, true), '{"is_mobile_sign_in_on": true}'::jsonb, 'a deactivated person elsewhere does not hold the number');
select is(app.auth_find_staff('+919822200901'), :a_reception::uuid, 'and it signs in this company''s person');
select is(pg_temp.switch(:b_owner, true), '{"is_mobile_sign_in_on": true}'::jsonb, 'a company where it is on already can press it again');
select is(pg_temp.switch(:a_owner, false), '{"is_mobile_sign_in_on": false}'::jsonb, 'switching off never asks');
update public.staff_profiles set status = 'active', disabled_at = null, disabled_reason = null where id = :b_field;
update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id = :tenant_b;
select is(pg_temp.switch(:a_owner, true), '{"is_mobile_sign_in_on": true}'::jsonb, 'a company that has it off does not hold the number');
select is(pg_temp.listed(pg_temp.switch(:b_owner, true)), jsonb_build_object(:b_field, 'used'), 'then it is the other company that must change its person''s number');

-- Only the Super Admin asks, and nobody reaches the list another way.
select is(pg_temp.switch(:a_manager, true), '"not_allowed"'::jsonb, 'a manager cannot use the switch');
select is(pg_temp.switch(:a_reception, true), '"not_allowed"'::jsonb, 'nor can anybody else');
select ok(not has_function_privilege('authenticated', 'app.mobile_sign_in_clashes(uuid)', 'execute'), 'signed-in people cannot call the list itself');
select ok(not has_function_privilege('anon', 'app.mobile_sign_in_clashes(uuid)', 'execute'), 'nor can visitors');

-- Nor can the setting be written past the switch, even by the Super Admin.
create function pg_temp.direct(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_got text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v_got := 'ok';
  exception when others then
    v_got := sqlstate || ' ' || sqlerrm;
  end;
  perform set_config('role', 'none', true);
  return v_got;
end;
$$;
update public.tenant_settings set is_mobile_sign_in_on = false where tenant_id = :tenant_a;
select is(pg_temp.direct(:a_owner, format('update public.tenant_settings set is_mobile_sign_in_on = true where tenant_id = %L', :tenant_a)),
  '42501 Mobile sign-in is switched in Sign-in Rules.', 'a direct write is refused');
select ok(not pg_temp.is_on(:tenant_a), 'and changes nothing');
select is(pg_temp.direct(:a_owner, format('update public.tenant_settings set idle_sign_out_minutes = idle_sign_out_minutes, is_mobile_sign_in_on = false where tenant_id = %L', :tenant_a)),
  'ok', 'a write that leaves it as it is goes through as before');

select * from finish();
rollback;
