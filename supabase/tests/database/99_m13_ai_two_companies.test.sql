-- The AI connection and the separation of two companies (M13). The Super Admin of each company has
-- connected the same AI app. Its key asks every function for the records of the other company, tries to
-- change the other company's rows, and uses parts of the other company's connection. Then the pages'
-- own doors are asked with the AI app's sign-in, which they must not know.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(15);

\set app_one '''c1a00000-0000-4000-8000-000000000001'''
\set app_two '''c1a00000-0000-4000-8000-000000000002'''
insert into auth.oauth_clients (id, registration_type, redirect_uris, grant_types, client_name, client_type, token_endpoint_auth_method) values
  (:app_one, 'dynamic', 'https://one.test.invalid/cb', 'authorization_code,refresh_token', 'App one', 'public', 'none'),
  (:app_two, 'dynamic', 'https://two.test.invalid/cb', 'authorization_code,refresh_token', 'App two', 'public', 'none');

create temp table sides as
select case t.val when :tenant_a then 'first' else 'second' end as who, t.tenant, o.tenant as other, w.val::uuid as owner,
       (select sp.id from public.staff_profiles sp where sp.user_id = w.val::uuid) as staff, null::uuid as session_id
from world t join world o on o.name = 'tenant' and o.tenant <> t.tenant join world w on w.tenant = t.tenant and w.name = 'owner'
where t.name = 'tenant';
do $$ declare r record; begin for r in select s.tenant, d.args from sides s, doors d loop perform pg_temp.fill(r.tenant, r.args); end loop; end; $$;

-- The AI switches on, and the app connected as the connect page and the sign-in service do it.
set local session_replication_role = replica;
update public.tenant_settings set is_ai_connector_on = true;
update public.roles r set ai_assistant = true from public.staff_profiles sp, sides s where sp.id = s.staff and r.id = sp.role_id;
update public.staff_profiles sp set ai_access_on = true from sides s where sp.id = s.staff;
set local session_replication_role = origin;
do $$
declare s record; v jsonb; v_id uuid;
begin
  for s in select * from sides loop
    perform pg_temp.login_as(s.owner);
    v := public.ai_connection_open('c1a00000-0000-4000-8000-000000000001', true);
    if not (v ->> 'ok')::boolean then raise exception 'not connected: %', v; end if;
    v_id := gen_random_uuid();
    insert into auth.oauth_consents (id, user_id, client_id, scopes) values (gen_random_uuid(), s.owner, 'c1a00000-0000-4000-8000-000000000001', 'email') on conflict do nothing;
    insert into auth.sessions (id, user_id, oauth_client_id, created_at) values (v_id, s.owner, 'c1a00000-0000-4000-8000-000000000001', now());
    update sides set session_id = v_id where who = s.who;
  end loop;
end;
$$;
select pg_temp.take_ids();

-- One question with a key put together from these parts; what it did is taken back.
create function pg_temp.key(p_user uuid, p_session uuid, p_client uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_strip_nulls(json_build_object('sub', p_user, 'role', 'authenticated', 'session_id', p_session, 'client_id', p_client))::text, true) $$;
create function pg_temp.ask_ai(p_user uuid, p_session uuid, p_client uuid, p_role text, p_sql text) returns text language plpgsql as $$
declare v text; v_did text; v_state text; v_hint text;
begin
  delete from wrote;
  begin
    perform pg_temp.key(p_user, p_session, p_client);
    perform set_config('role', p_role, true);
    execute p_sql into v;
    perform set_config('role', 'none', true);
    select string_agg(distinct left(w.tenant::text, 2) || ':' || w.t, ' ') into v_did from wrote w;
    raise exception using errcode = 'P0B0B', message = coalesce('did ' || v_did || '|', '|') || coalesce(v, '');
  exception when sqlstate 'P0B0B' then v := sqlerrm;
    when others then get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint; v := 'refused ' || v_state || ' ' || coalesce(nullif(v_hint, ''), '-');
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.ai(p_who text, p_sql text) returns text language sql as $$
  select pg_temp.ask_ai(s.owner, s.session_id, 'c1a00000-0000-4000-8000-000000000001', 'authenticated', p_sql) from sides s where s.who = p_who $$;

select is((select string_agg(who, ' ' order by who) from sides s where pg_temp.ai(s.who, 'select (public.my_access() ->> ''tenant_id'')::text') = '|' || s.tenant), 'first second', 'the key of each company works, for its own company');

-- ================================================================================ 1. reading
\ir _reads.psql
create temp table answers as
select c.n, c.f, c.arg, c.q, c.tenant, s.tenant as by_tenant, pg_temp.ai(s.who, c.q) as a from calls c, sides s;
create temp table shown as
select a.f, a.arg, a.by_tenant = a.tenant as is_own, array_agg(distinct i.t || ' ' || i.id) as what
from answers a cross join lateral pg_temp.words(a.a) u join ids i on i.id = u and i.tenant = a.tenant
where position(u in a.q) = 0 group by 1, 2, 3;
select is((select string_agg(distinct f || ' (' || arg || '): ' || array_to_string(what, ' '), e'\n') from shown where not is_own), null,
          'no function answers an AI app with an id, order number, bill number, mobile or name of the other company');
select cmp_ok((select count(distinct f)::int from shown where is_own), '>', 60, 'while the own company''s records are answered');
create temp table seen (who text, t text, own bigint, others bigint);
do $$
declare r record; s record; v text;
begin
  for r in select c.relname as t from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped
           where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and has_table_privilege('authenticated', c.oid, 'select') loop
    for s in select * from sides loop
      v := pg_temp.ai(s.who, format('select count(*) filter (where tenant_id = %L) || '' '' || count(*) filter (where tenant_id is distinct from %L) from public.%I', s.tenant, s.tenant, r.t));
      if v like '|%' then insert into seen values (s.who, r.t, split_part(substr(v, 2), ' ', 1)::bigint, split_part(substr(v, 2), ' ', 2)::bigint); end if;
    end loop;
  end loop;
end;
$$;
select is((select string_agg(who || ' ' || t, ', ') from seen where others > 0), null, 'and no table shows it a row of the other company');
select cmp_ok((select count(*)::int from seen where own > 0), '>', 80, 'while it shows rows of the own');
select is(pg_temp.ai('first', 'select count(*)::text from storage.objects where name like ''' || :tenant_b || '%'''), '|0', 'no stored file either');

-- ================================================================================ 2. changing
create temp table changes as
select s.who, d.action, x[1] as token, pg_temp.ai(s.who, pg_temp.door_sql_with(d.door, d.action, d.args, s.tenant, s.other, x[1])) as a
from sides s, doors d, lateral (select distinct x from regexp_matches(d.args, '(?<![a-z0-9])@([a-z_0-9]+)', 'g') x) k where d.door = 'direct';
select is((select string_agg(c.who || ' ' || c.action || ' ' || c.token || ': ' || c.a, e'\n') from changes c join sides s using (who)
           where c.a like 'did %' and split_part(c.a, '|', 1) ~ ('(did| )' || left(s.other::text, 2) || ':')), null, 'no action an AI app can ask for touches a row of the other company');
create temp table rows_tried as
select s.who, u.t, pg_temp.ai(s.who, format('select public.keyed_write(%L, ''update'', %L, %L, gen_random_uuid()::text)::text', u.t, i.id, '{"is_active": false}'::jsonb)) as a
from sides s, unnest(app.request_key_write_tables()) u(t), lateral (select id from ids where ids.t = u.t and ids.tenant = s.other limit 1) i;
select is((select string_agg(who || ' ' || r.t || ': ' || a, e'\n') from rows_tried r join sides s using (who) where split_part(a, '|', 1) ~ ('(did| )' || left(s.other::text, 2) || ':')), null, 'and no list takes a change of the other company''s row');

-- ================================================================================ 3. somebody else's connection
select is((select string_agg(x.what || ': ' || x.a, e'\n') from (
  select 'their session' as what, pg_temp.ask_ai(a.owner, b.session_id, :app_one, 'authenticated', 'select coalesce(app.current_tenant_id()::text, ''nobody'')') as a from sides a, sides b where a.who = 'first' and b.who = 'second'
  union all select 'their person', pg_temp.ask_ai(b.owner, a.session_id, :app_one, 'authenticated', 'select coalesce(app.current_tenant_id()::text, ''nobody'')') from sides a, sides b where a.who = 'first' and b.who = 'second'
  union all select 'an app that is not connected', pg_temp.ask_ai(a.owner, a.session_id, :app_two, 'authenticated', 'select coalesce(app.current_tenant_id()::text, ''nobody'')') from sides a where a.who = 'first'
  union all select 'no app named', pg_temp.ask_ai(a.owner, a.session_id, null, 'authenticated', 'select coalesce(app.current_tenant_id()::text, ''nobody'')') from sides a where a.who = 'first'
  union all select 'no session', pg_temp.ask_ai(a.owner, null, :app_one, 'authenticated', 'select coalesce(app.current_tenant_id()::text, ''nobody'')') from sides a where a.who = 'first') x
  where x.a <> '|nobody'), null, 'a key put together from parts of two connections is nobody''s');

create function pg_temp.browser(p_who text, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(s.owner) from sides s where s.who = p_who;
  begin
    set local role authenticated;
    execute p_sql into v;
  exception when others then get stacked diagnostics v = pg_exception_hint; v := 'refused ' || v;
  end;
  reset role;
  return v;
end;
$$;
select is(pg_temp.browser('first', format('select public.ai_disconnect(%L)::text', (select c.id from app_auth.ai_connections c join sides s on s.tenant = c.tenant_id where s.who = 'second'))), 'refused not_found', 'a Super Admin cannot end a connection of the other company');
select is(pg_temp.browser('first', 'select public.ai_disconnect(p_scope => ''all'') ->> ''ended'''), '1', 'and "disconnect everybody" ends those of the own company only');
select isnt(pg_temp.ai('second', 'select app.current_tenant_id()::text'), '|nobody', 'the other company''s AI app still works');
select is((select string_agg(n, ', ') from (
  select 'person' as n, pg_temp.browser('first', format('select public.ai_activity(p_all => true, p_staff => %L)::text', (select staff from sides where who = 'second'))) as a
  union all select 'role', pg_temp.browser('first', format('select public.ai_activity(p_all => true, p_role => %L)::text', (select sp.role_id from sides s join public.staff_profiles sp on sp.id = s.staff where s.who = 'second')))) x where a <> '[]'), null,
  'the AI activity of the other company''s people is not shown');

-- ================================================================================ 4. the doors of the pages
-- They take the number of a sign-in to HomeDesk. The number of an AI app's sign-in is not one.
create temp table by_session as
select d.door, d.action, pg_temp.ask_ai(null, null, null, 'service_role', replace(pg_temp.door_sql(d.door, d.action, d.args, s.tenant), '$session', quote_literal(s.session_id))) as a
from doors d, sides s where s.who = 'second' and d.door <> 'direct';
select cmp_ok((select count(*)::int from by_session), '>', 150, 'every action of the pages is asked with the AI app''s sign-in');
select is((select string_agg(door || ' ' || action || ': ' || a, e'\n') from by_session where a !~ '^refused (42501|P0002) '), null, 'and every one refuses it');

select * from finish();
rollback;
