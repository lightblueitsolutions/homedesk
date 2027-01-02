-- A sign-in that was opened before the person was changed (M13). The office person of the first location
-- signs in and keeps the page open; then the role, the location, a right or the account is changed. Every
-- function, table and action is asked with the old sign-in and with a new one: both must be answered the
-- same, so a right that was taken away is gone at the next press and not at the next sign-in.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(21);

create temp table sides as
select t.tenant, o.tenant as other, w.val::uuid as owner
from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant join world w on w.tenant = t.tenant and w.name = 'owner'
where t.name = 'tenant' and t.tenant = :tenant_a;
do $$ declare r record; begin for r in select s.tenant, d.args from sides s, doors d loop perform pg_temp.fill(r.tenant, r.args); end loop; end; $$;
select pg_temp.take_ids();
\ir _reads.psql

\set one   '''d1b00000-0000-4000-8000-000000000001'''
\set two   '''d1b00000-0000-4000-8000-000000000002'''

-- Two sign-ins of the person: the old one is opened now, the new one after each change.
create temp table signed (which text primary key, claims text);
insert into signed select 'old', null;
do $$ begin perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002'); end; $$;
update signed set claims = current_setting('request.jwt.claims') where which = 'old';
create function pg_temp.ask(p_which text, p_role text, p_sql text) returns text language plpgsql as $$
declare v text; v_did text; v_state text; v_hint text; v_claims text := (select claims from signed where which = p_which);
begin
  delete from wrote;
  begin
    perform set_config('request.jwt.claims', case p_role when 'service_role' then '' else v_claims end, true);
    perform set_config('role', p_role, true);
    execute replace(p_sql, '$session', quote_literal(v_claims::jsonb ->> 'session_id')) into v;
    perform set_config('role', 'none', true);
    select string_agg(distinct w.t || ':' || w.what, ' ') into v_did from wrote w;
    raise exception using errcode = 'P0B0B', message = coalesce('did ' || v_did || '|', '|') || coalesce(v, '');
  exception when sqlstate 'P0B0B' then v := sqlerrm;
    when others then get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint; v := 'refused ' || v_state || ' ' || coalesce(nullif(v_hint, ''), '-');
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- Everything a person can ask: the functions, the rows of every table, every action.
create temp table asked as
select 'read ' || f || ' ' || arg as what, 'authenticated' as as_role, q from (select distinct on (f, arg) f, arg, q from calls order by f, arg, n) c
union all select 'table ' || c.relname, 'authenticated', format('select count(*) || '' '' || coalesce(md5(string_agg(x::text, '','' order by x::text)), '''') from public.%I x', c.relname)
from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and has_table_privilege('authenticated', c.oid, 'select')
  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped)
union all select 'file ' || o.name, 'authenticated', format('select count(*)::text from storage.objects where name = %L', o.name) from storage.objects o where o.name like :tenant_a || '%'
union all select 'action ' || door || ' ' || action, case door when 'direct' then 'authenticated' else 'service_role' end, pg_temp.door_sql(door, action, args, :tenant_a) from doors;
-- An action's answer names new records, so of an action only what it wrote or why it was refused counts.
create temp table heard (after text, which text, what text, a text);
create function pg_temp.hear(p_after text) returns void language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002');
  delete from signed where which = 'new';
  insert into signed values ('new', current_setting('request.jwt.claims'));
  insert into heard select p_after, s.which, k.what,
    regexp_replace(case when k.what like 'action %' then split_part(x.a, '|', 1) else x.a end, '"(session_id|current_session|is_current|is_this_device)": ?[^,}]*', '', 'g')
  from signed s, asked k, lateral (select pg_temp.ask(s.which, k.as_role, k.q) as a) x;
end;
$$;
-- A list whose order nobody asked for can come in another order the next time: what is in it has to be the same.
create function pg_temp.unordered(p jsonb) returns jsonb language plpgsql immutable as $$
begin
  return case jsonb_typeof(p)
    when 'array' then (select coalesce(jsonb_agg(pg_temp.unordered(x) order by pg_temp.unordered(x)), '[]') from jsonb_array_elements(p) x)
    when 'object' then (select coalesce(jsonb_object_agg(k, pg_temp.unordered(x)), '{}') from jsonb_each(p) e(k, x))
    else p end;
end;
$$;
create function pg_temp.same(p_old text, p_new text) returns boolean language plpgsql as $$
begin
  return p_old is not distinct from p_new or pg_temp.unordered(substr(p_old, 2)::jsonb) = pg_temp.unordered(substr(p_new, 2)::jsonb) and left(p_old, 1) = left(p_new, 1);
exception when others then
  return false;
end;
$$;
create function pg_temp.differ(p_after text) returns text language sql as $$
  select string_agg(o.what || ': old ' || left(o.a, 90) || ' / new ' || left(n.a, 90), e'\n' order by o.what) from heard o join heard n using (after, what)
  where o.after = p_after and o.which = 'old' and n.which = 'new' and not pg_temp.same(o.a, n.a) and o.what !~ '^read (my_sessions|my_sign_ins) ' and o.what <> 'table activity_log' $$;
create function pg_temp.worked(p_after text) returns bigint language sql as $$
  select count(*) from heard where after = p_after and which = 'old' and (a like 'did %' or (a like '|%' and a !~ '^\|(0 |false|\[\]|\{\}|)$')) $$;
create function pg_temp.of(p_after text, p_what text) returns text language sql as $$ select a from heard where after = p_after and which = 'old' and what = p_what $$;
-- As the staff page does it: the role, the location that is left and the new one.
create function pg_temp.set_person(p_role uuid, p_branch uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  update public.staff_profiles set role_id = p_role where id = 'd1c00000-0000-4000-8000-000000000002';
  insert into public.staff_branches (tenant_id, staff_id, branch_id) values ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000002', p_branch)
    on conflict (staff_id, branch_id) do update set is_active = true;
  update public.staff_branches set is_active = false where staff_id = 'd1c00000-0000-4000-8000-000000000002' and branch_id <> p_branch and is_active;
end;
$$;
select role_id as r_office from public.staff_profiles where id = :a_manager \gset
select role_id as r_field from public.staff_profiles where id = :a_field1 \gset

-- ================================================================================ as it was
select pg_temp.hear('nothing');
select is(pg_temp.differ('nothing'), null, 'the two sign-ins of one person are answered the same');
select cmp_ok(pg_temp.worked('nothing'), '>', 150::bigint, 'and the person can do much');
select matches(pg_temp.ask('old', 'authenticated', 'select string_agg(distinct branch_id::text, '','') from public.jobs'), :one, 'they see the orders of their location');

-- ================================================================================ another role
select pg_temp.set_person(:'r_field', :one);
select pg_temp.hear('role');
select is(pg_temp.differ('role'), null, 'after a change of role the old sign-in has the rights of the new role');
select is((select string_agg(what, ', ' order by what) from heard h join doors d on h.what = 'action ' || d.door || ' ' || d.action
           where h.after = 'role' and h.which = 'old' and h.a like 'did %' and h.what in ('action complaints_action create_complaint', 'action jobs_action set_job_dispatch', 'action money_action record_payment', 'action admin_action save_staff', 'action announcements_action send')), null,
          'and none of the old one');

select is(pg_temp.ask('old', 'authenticated', 'select app.manages_branch(''d1b00000-0000-4000-8000-000000000001'')::text'), '|false', 'and nobody without a manager''s role manages the location any more');

-- ================================================================================ another location
select pg_temp.set_person(:'r_office', :two);
select pg_temp.hear('location');
select is(pg_temp.differ('location'), null, 'after a move to another location the old sign-in works there');
select is(pg_temp.ask('old', 'authenticated', 'select count(*)::text from public.jobs where branch_id = ''d1b00000-0000-4000-8000-000000000001'' and ''d1c00000-0000-4000-8000-000000000002'' <> all (array_remove(array[first_entry_by, created_by, driver_staff_id], null))'), '|0', 'and only there: no order of the old location is read');
select is((select string_agg(h.what || ' ' || h.a, e'\n') from heard h join doors d on h.what = 'action ' || d.door || ' ' || d.action
           where h.after = 'location' and h.which = 'old' and h.a ~ 'did .*(^|[ ])(jobs|payments|trips|complaints|job_notes):'), null, 'or changed');

-- ================================================================================ a right, and an area at the location
select pg_temp.set_person(:'r_office', :one);
set local session_replication_role = replica;
create temp table kept as select id, is_granted from public.role_permissions where role_id = :'r_office';
update public.role_permissions set is_granted = false where role_id = :'r_office';
set local session_replication_role = origin;
select pg_temp.hear('rights');
select is(pg_temp.differ('rights'), null, 'after the rights of the role are taken away the old sign-in has none');
select is(pg_temp.ask('old', 'authenticated', 'select count(*)::text from public.jobs where ''d1c00000-0000-4000-8000-000000000002'' <> all (array_remove(array[first_entry_by, created_by, driver_staff_id], null))'), '|0', 'no order of others is read any more');
set local session_replication_role = replica;
update public.role_permissions p set is_granted = k.is_granted from kept k where k.id = p.id;
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
select :tenant_a, :a_manager, :one, a from (select distinct app.permission_area(key) as a from public.permission_keys where app.permission_area(key) is not null) x;
set local session_replication_role = origin;
select pg_temp.hear('areas');
select is(pg_temp.differ('areas'), null, 'after the areas are switched off at the location the old sign-in follows');
select cmp_ok(pg_temp.worked('areas'), '<', pg_temp.worked('nothing') / 2, 'and can do much less');
delete from public.staff_module_exclusions where staff_id = :a_manager;

-- ================================================================================ the account or the sign-in ended
create temp table ends (n serial, after text, do_sql text, undo_sql text);
insert into ends (after, do_sql, undo_sql) values
  ('switched off', 'update public.staff_profiles set status = ''disabled'', disabled_at = now(), disabled_reason = ''Left'' where id = %L', 'update public.staff_profiles set status = ''active'', disabled_at = null, disabled_reason = null where id = %L'),
  ('suspended', 'update public.staff_profiles set status = ''suspended'', suspended_at = now(), suspended_reason = ''Check'' where id = %L', 'update public.staff_profiles set status = ''active'', suspended_at = null, suspended_reason = null where id = %L'),
  ('signed out by the office', 'update app_auth.sessions set revoked_at = now(), revoked_reason = ''signed_out'' where user_id = %L', 'update app_auth.sessions set revoked_at = null, revoked_reason = null where user_id = %L'),
  ('older than 7 days', 'update app_auth.sessions set created_at = now() - interval ''8 days'' where user_id = %L', 'update app_auth.sessions set created_at = now() where user_id = %L'),
  ('not used for long', 'update app_auth.sessions set last_seen_at = now() - interval ''30 days'' where user_id = %L', 'update app_auth.sessions set last_seen_at = now() where user_id = %L'),
  ('the company is suspended', 'update public.tenant_subscriptions set status = ''suspended'' where tenant_id = ''d1000000-0000-4000-8000-000000000000'' and %L is not null', 'update public.tenant_subscriptions set status = ''active'' where tenant_id = ''d1000000-0000-4000-8000-000000000000'' and %L is not null');
do $$
declare r record;
begin
  for r in select * from ends order by n loop
    set local session_replication_role = replica;
    execute format(r.do_sql, 'd1c00000-0000-4000-8000-000000000002');
    set local session_replication_role = origin;
    insert into heard select r.after, 'old', k.what, pg_temp.ask('old', k.as_role, k.q) from asked k;
    set local session_replication_role = replica;
    execute format(r.undo_sql, 'd1c00000-0000-4000-8000-000000000002');
    set local session_replication_role = origin;
  end loop;
end;
$$;
select is((select string_agg(h.what || ': ' || left(h.a, 120), e'\n' order by h.what) from heard h where h.after = e.after
             -- Signing out is what an ended sign-in may still do, and one action answers that it wrote nothing.
             and h.what <> 'action direct my_session_end' and h.a <> '|{"ok": true, "data": {"logged": 0}}'
             and (h.a like 'did %' or (h.what like 'table %' and h.a !~ '^\|0 ') or (h.what like 'file %' and h.a <> '|0')
                  or (h.what like 'action %' and h.a not like 'refused %')
                  or (h.what like 'read %' and exists (select 1 from pg_temp.words(h.a) u join ids i on i.id = u join asked k on k.what = h.what where position(u in k.q) = 0)))),
          null, 'nothing is read or changed once: ' || e.after)
from ends e order by e.n;
update public.branch_managers set is_active = true where staff_id = :a_manager and branch_id = :one;
select pg_temp.hear('nothing again');
select cmp_ok(pg_temp.worked('nothing again'), '=', pg_temp.worked('nothing'), 'and all of it works again after that');
select is((select count(*)::int from asked where what like 'action %'), (select count(*)::int from doors), 'every action was asked');

select * from finish();
rollback;
