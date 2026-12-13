-- my_access in one query (slow-clicks audit step 2, DL-2833, card TC-P9M32-01).
-- The new public.my_access() must give exactly the answer of the old one (kept below as
-- pg_temp.old_my_access, a copy of its last definition) for every person, in every kind of session,
-- after role grants change, and must give nothing to anyone who should get nothing.
begin;
\ir _fixtures.psql

select plan(29);

create function pg_temp.old_my_access()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_staff_id uuid := app.current_staff_id();
  v_sp   public.staff_profiles%rowtype;
  v_role public.roles%rowtype;
  v_ts   public.tenant_settings%rowtype;
begin
  if v_staff_id is null then
    if app.is_platform_user() then
      return jsonb_build_object(
        'kind', 'platform',
        'user_id', auth.uid(),
        'full_name', (select pa.full_name from public.platform_admins pa where pa.user_id = auth.uid()),
        'platform_role', (select pa.platform_role from public.platform_admins pa where pa.user_id = auth.uid()),
        'idle_minutes', 30);
    end if;
    return null;
  end if;
  select * into v_sp from public.staff_profiles where id = v_staff_id;
  select * into v_role from public.roles where id = v_sp.role_id;
  select * into v_ts from public.tenant_settings where tenant_id = v_sp.tenant_id;
  return jsonb_build_object(
    'kind', 'staff',
    'user_id', auth.uid(),
    'staff_id', v_sp.id,
    'tenant_id', v_sp.tenant_id,
    'company', (select t.display_name from public.tenants t where t.id = v_sp.tenant_id),
    'full_name', v_sp.full_name,
    'username', v_sp.username,
    'role_name', v_role.name,
    'is_owner', app.is_owner(),
    'landing', app.auth_landing(v_sp.id),
    'idle_minutes', v_ts.idle_sign_out_minutes,
    'may_change_own_password', v_ts.is_own_password_change_allowed,
    'branch_ids', to_jsonb(app.visible_branch_ids()),
    'words', jsonb_build_object('branch', v_ts.branch_label_singular, 'branches', v_ts.branch_label_plural,
                                'head', v_ts.branch_head_label),
    'permissions', coalesce((
      select jsonb_object_agg(pk.key, app.permission_scope(pk.key))
      from public.permission_keys pk
      where app.permission_scope(pk.key) is not null), '{}'::jsonb));
end;
$function$

;

-- Signs in as p_user (a fresh live session; an AI assistant's session when p_ai), then reads the old
-- answer as the test runner and the new one as the signed-in person, exactly as the app does.
create function pg_temp.both_answers(p_user uuid, p_ai boolean default false,
                                     out old_answer jsonb, out new_answer jsonb)
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  if p_ai then
    update app_auth.sessions set is_ai_connector = true
    where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid
      and kind = 'staff'; -- only staff can connect an AI assistant (sessions_ai_is_staff)
  end if;
  old_answer := pg_temp.old_my_access();
  execute 'set local role authenticated';
  new_answer := public.my_access();
  execute 'reset role';
end;
$$;

-- Every person who can sign in: both companies' staff (every role and branch scope) and the
-- platform users. Returns how many of them got a different answer, and how many were compared.
create function pg_temp.mismatches(p_ai boolean, out bad int, out compared int)
language plpgsql as $$
declare
  v_user uuid;
  v_old jsonb;
  v_new jsonb;
begin
  bad := 0; compared := 0;
  for v_user in
    select sp.user_id from public.staff_profiles sp where sp.user_id is not null
    union
    select pa.user_id from public.platform_admins pa
  loop
    select a.old_answer, a.new_answer into v_old, v_new from pg_temp.both_answers(v_user, p_ai) a;
    -- ai_menu is new in §22 (checked against my_ai_menu in 99_ai_assistant); the rest must match.
    v_new := v_new - 'ai_menu';
    compared := compared + 1;
    if v_old is distinct from v_new then
      bad := bad + 1;
      raise notice 'my_access differs for % (ai %): old % new %', v_user, p_ai, v_old, v_new;
    end if;
  end loop;
end;
$$;

-- 1. The same answer for everyone, today's grants.
select is((select bad from pg_temp.mismatches(false)), 0, 'same answer as before for every person (normal session)');
select ok((select compared from pg_temp.mismatches(false)) >= 8, 'every seeded person was compared');
select is((select bad from pg_temp.mismatches(true)), 0, 'same answer as before for every person (AI assistant session)');

-- 1b. Standard 6.1 §22 (DL-3920): ai_menu comes in the same answer (no extra trip for the staff
-- frame) and is exactly my_ai_menu: the role's one AI setting and the plan, no company switch.
create function pg_temp.menu_answers(p_user uuid, out from_access jsonb, out from_menu jsonb)
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  execute 'set local role authenticated';
  from_access := public.my_access() -> 'ai_menu';
  from_menu := to_jsonb(public.my_ai_menu());
  execute 'reset role';
end;
$$;
select is((select count(*)::int from public.staff_profiles sp, lateral pg_temp.menu_answers(sp.user_id) m
           where sp.user_id is not null and sp.status = 'active' and m.from_access is distinct from m.from_menu), 0,
          'my_access gives the same AI menu answer as my_ai_menu for every person');

-- 2. Standard 6.1 §22 (DL-3904): an AI assistant gets the person's own role permissions (no
-- separate allow-list any more), but is never treated as the company owner.
select is((select count(*)::int from public.staff_profiles sp,
                  lateral pg_temp.both_answers(sp.user_id, true) a,
                  lateral pg_temp.both_answers(sp.user_id, false) n
           where sp.user_id is not null and sp.status = 'active'
             and (a.new_answer -> 'permissions') is distinct from (n.new_answer -> 'permissions')), 0,
          'an AI assistant''s session gets exactly the person''s own permissions');
select is((select count(*)::int from public.staff_profiles sp,
                  lateral pg_temp.both_answers(sp.user_id, true) a
           where sp.user_id is not null and (a.new_answer ->> 'is_owner')::boolean), 0,
          'an AI assistant''s session is never the company owner');

-- 3. Change grants in many ways, then compare again (built-in and custom roles, both companies).
savepoint grants;
-- Test setup only: database triggers are off while the test rewrites grants, and back on before
-- any check runs. No rule of the function under test is touched.
set local session_replication_role = replica;
-- Some granted rows become "own", some "verification_only", some are switched off.
update public.role_permissions rp
set scope = case (abs(hashtext(rp.id::text)) % 3) when 0 then 'own' when 1 then 'verification_only' else rp.scope end,
    is_granted = (abs(hashtext(rp.permission_key || rp.role_id::text)) % 4) <> 0;
-- And every role gets a few extra grants it did not have.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select r.tenant_id, r.id, pk.key, (array['full', 'own', 'verification_only'])[1 + abs(hashtext(pk.key || r.id::text)) % 3], true
from public.roles r cross join public.permission_keys pk
where abs(hashtext(pk.key || r.id::text)) % 5 = 0
on conflict (role_id, permission_key) do nothing;
set local session_replication_role = origin;
select is((select bad from pg_temp.mismatches(false)), 0, 'same answer after grants change (normal session)');
select is((select bad from pg_temp.mismatches(true)), 0, 'same answer after grants change (AI assistant session)');

-- 4. A role switched off gives no rights at all (Owner aside, as before).
set local session_replication_role = replica;
update public.roles set is_active = false where not (is_built_in and base_key = 'owner');
set local session_replication_role = origin;
select is((select bad from pg_temp.mismatches(false)), 0, 'same answer with every non-Owner role switched off');
select is((select count(*)::int from public.staff_profiles sp
           join public.roles r on r.id = sp.role_id
           cross join lateral pg_temp.both_answers(sp.user_id) a
           where sp.user_id is not null and not (r.is_built_in and r.base_key = 'owner')
             and a.new_answer -> 'permissions' <> '{}'::jsonb), 0,
          'a person whose role is switched off has no rights');
rollback to savepoint grants;

-- 5. No grants at all: an empty list, never anything else.
savepoint none;
set local session_replication_role = replica;
delete from public.role_permissions rp using public.roles r
where r.id = rp.role_id and not (r.is_built_in and r.base_key = 'owner');
set local session_replication_role = origin;
select is((select bad from pg_temp.mismatches(false)), 0, 'same answer with no grants');
select is((select count(*)::int from public.staff_profiles sp
           join public.roles r on r.id = sp.role_id
           cross join lateral pg_temp.both_answers(sp.user_id) a
           where sp.user_id is not null and not (r.is_built_in and r.base_key = 'owner')
             and a.new_answer -> 'permissions' <> '{}'::jsonb), 0,
          'no grants means no rights');
rollback to savepoint none;

-- 6. Only one's own company: every right comes from the person's own role in their own company.
select is((select count(*)::int from public.staff_profiles sp
           join public.roles r on r.id = sp.role_id
           cross join lateral pg_temp.both_answers(sp.user_id) a
           cross join lateral jsonb_object_keys(a.new_answer -> 'permissions') k
           where sp.user_id is not null and not (r.is_built_in and r.base_key = 'owner')
             and not exists (select 1 from public.role_permissions rp
                             where rp.role_id = sp.role_id and rp.tenant_id = sp.tenant_id
                               and rp.permission_key = k and rp.is_granted)), 0,
          'every right listed comes from the person''s own role in their own company');
select is((select count(*)::int from public.staff_profiles sp
           cross join lateral pg_temp.both_answers(sp.user_id) a
           where sp.user_id is not null and (a.new_answer ->> 'tenant_id')::uuid is distinct from sp.tenant_id), 0,
          'everyone is answered with their own company');
select is((select count(*)::int from public.staff_profiles sp
           cross join lateral pg_temp.both_answers(sp.user_id) a
           cross join lateral jsonb_array_elements_text(a.new_answer -> 'branch_ids') b
           where sp.user_id is not null
             and not exists (select 1 from public.branches br where br.id = b::uuid and br.tenant_id = sp.tenant_id)), 0,
          'no branch of another company is ever listed');

-- 7. People who must get nothing.
select set_config('request.jwt.claims', '', true);
select is(pg_temp.old_my_access(), null::jsonb, 'nobody signed in: nothing (old)');
set local role authenticated;
select is(public.my_access(), null::jsonb, 'nobody signed in: nothing');
reset role;

-- Locked and disabled people.
savepoint locked;
update public.staff_profiles set status = 'locked' where user_id = (select user_id from public.staff_profiles where user_id is not null order by username limit 1);
select is((select a.new_answer from pg_temp.both_answers((select user_id from public.staff_profiles where status = 'locked' limit 1)) a), null::jsonb,
          'a locked person: nothing');
select is((select bad from pg_temp.mismatches(false)), 0, 'and the same answer as before for everyone');
rollback to savepoint locked;

-- Ended, idle and code-not-entered sessions.
create function pg_temp.answer_after(p_user uuid, p_change text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  execute format('update app_auth.sessions set %s where session_id = %L', p_change,
                 current_setting('request.jwt.claims')::jsonb ->> 'session_id');
  execute 'set local role authenticated';
  v := public.my_access();
  execute 'reset role';
  return v;
end;
$$;
select is(pg_temp.answer_after((select user_id from public.staff_profiles where user_id is not null order by username limit 1),
                               'revoked_at = now(), revoked_reason = ''signed_out'''), null::jsonb, 'an ended session: nothing');
select is(pg_temp.answer_after((select user_id from public.staff_profiles where user_id is not null order by username limit 1),
                               'last_seen_at = now() - interval ''3 hours'''), null::jsonb, 'an idle session: nothing');
select is(pg_temp.answer_after((select user_id from public.staff_profiles where user_id is not null order by username limit 1),
                               'needs_code = true, code_verified_at = null'), null::jsonb, 'a sign-in waiting for its code: nothing');

-- A suspended company: nothing, as before.
savepoint paused;
set local session_replication_role = replica;
insert into public.tenant_subscriptions (tenant_id, plan_id, status)
select sp.tenant_id, (select p.id from public.plans p order by p.id limit 1), 'suspended' from public.staff_profiles sp where sp.user_id is not null order by sp.username limit 1
on conflict (tenant_id) do update set status = 'suspended';
set local session_replication_role = origin;
select is((select a.new_answer from pg_temp.both_answers((select user_id from public.staff_profiles where user_id is not null order by username limit 1)) a),
          null::jsonb, 'a person of a suspended company: nothing');
select is((select bad from pg_temp.mismatches(false)), 0, 'and the same answer as before for everyone');
rollback to savepoint paused;

-- Read-only and scheduled-for-removal companies (normal and AI sessions): the same answer as before.
savepoint states;
set local session_replication_role = replica;
insert into public.tenant_subscriptions (tenant_id, plan_id, status)
select t.id, (select p.id from public.plans p order by p.id limit 1), 'read_only' from public.tenants t
on conflict (tenant_id) do update set status = 'read_only';
set local session_replication_role = origin;
select is((select bad from pg_temp.mismatches(false)) + (select bad from pg_temp.mismatches(true)), 0,
          'same answer as before in a read-only company');
set local session_replication_role = replica;
update public.tenant_subscriptions set status = 'scheduled_for_removal';
set local session_replication_role = origin;
select is((select bad from pg_temp.mismatches(false)) + (select bad from pg_temp.mismatches(true)), 0,
          'same answer as before in a company scheduled for removal');
rollback to savepoint states;

-- 8. The rights are still only what the person may run: same grants for the function.
select ok(has_function_privilege('authenticated', 'public.my_access()', 'execute'), 'signed-in people may ask who they are');
select ok(not has_function_privilege('anon', 'public.my_access()', 'execute'), 'visitors may not run it');
select is((select count(*)::int from public.staff_profiles sp
           cross join lateral pg_temp.both_answers(sp.user_id) a
           where sp.user_id is not null and a.new_answer ->> 'user_id' is distinct from sp.user_id::text), 0,
          'everyone is answered about themselves only');

select * from finish();
rollback;
