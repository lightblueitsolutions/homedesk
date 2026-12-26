-- Standard 6.3 (Role Master) database part: New Role and Duplicate save through save_role, the
-- Owner role is never duplicated, description and "access saved at" for New badges.
-- Thread B of the standard 6.1 build, DL-3210..3214, cards TC-P10M3-01..02.
begin;
\ir _fixtures.psql

select plan(17);

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.42'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;
create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
create function pg_temp.role_id(p_tenant uuid, p_key text) returns uuid
language sql as $$ select id from public.roles where tenant_id = p_tenant and is_built_in and base_key = p_key $$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);

select ok((select bool_and(access_saved_at is not null) from public.roles), 'every existing role has an access-saved time');

-- New Role from nothing.
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', null, 'name', 'Night desk', 'description', 'Evening front desk',
  'permissions', '{"jobs.view_queue": "full", "jobs.dispatch": "full"}'::jsonb)),
  'ok', 'the Owner creates a role from New Role');
select is((select description from public.roles where tenant_id = :tenant_a and name = 'Night desk'), 'Evening front desk',
  'with its description');
select is((select count(*)::int from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.name = 'Night desk' and rp.is_granted), 2, 'and exactly the access chosen');
select is((select copied_from_role_id from public.roles where name = 'Night desk'), null, 'not a copy');

-- Duplicate: pre-filled on screen, saved only now, remembers its source.
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'Field Staff (copy)', 'copied_from_role_id', pg_temp.role_id(:tenant_a, 'field_staff'),
  'permissions', (select jsonb_object_agg(rp.permission_key, rp.scope) from public.role_permissions rp
                  where rp.role_id = pg_temp.role_id(:tenant_a, 'field_staff') and rp.is_granted))),
  'ok', 'a duplicate of Field Staff saves, own-jobs Redeem points included (DL-3203)');
select is((select copied_from_role_id from public.roles where name = 'Field Staff (copy)'),
  pg_temp.role_id(:tenant_a, 'field_staff'), 'and remembers where it came from');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'Owner (copy)', 'copied_from_role_id', pg_temp.role_id(:tenant_a, 'owner'), 'permissions', '{}'::jsonb)),
  'role_owner_copy', 'the Owner role cannot be duplicated');
select is(pg_temp.door((select owner from s), 'copy_role', jsonb_build_object(
  'source_role_id', pg_temp.role_id(:tenant_a, 'owner'), 'name', 'Owner copy')),
  'role_owner_copy', 'not through the old Copy door either');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'Borrowed', 'copied_from_role_id', pg_temp.role_id(:tenant_b, 'cashier'), 'permissions', '{}'::jsonb)),
  'role_invalid', 'another company''s role cannot be the source');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'night DESK', 'permissions', '{}'::jsonb)),
  'name_taken', 'a new role''s name must be unique in the company');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'Long note', 'description', repeat('x', 301), 'permissions', '{}'::jsonb)),
  'description_invalid', 'a description over 300 characters is refused');
select is(pg_temp.door((select manager from s), 'save_role', jsonb_build_object(
  'name', 'Manager made', 'permissions', '{}'::jsonb)),
  'not_allowed', 'a branch manager cannot create roles');
select is(pg_temp.door((select b_owner from s), 'save_role', jsonb_build_object(
  'role_id', (select id from public.roles where name = 'Night desk'), 'name', 'Taken', 'permissions', '{}'::jsonb)),
  'role_invalid', 'another company''s Owner cannot change this role');

-- Saving moves "access saved at" (New badges clear).
update public.roles set access_saved_at = '2026-01-01' where name = 'Night desk';
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', (select id from public.roles where name = 'Night desk'), 'name', 'Night desk',
  'permissions', '{"jobs.view_queue": "full"}'::jsonb)), 'ok', 'the Owner saves the role again');
select ok((select access_saved_at > now() - interval '1 minute' from public.roles where name = 'Night desk'),
  'its access-saved time moves to now');

select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*)::int from public.admin_roles_overview() where is_owner_like), 1,
  'the roles list marks the Owner role as the one not to duplicate');
reset role;

select * from finish();
rollback;
