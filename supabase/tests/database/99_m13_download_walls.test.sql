-- The full company download and the photo of the booking page, tried by the other company (M13). A
-- download that is ready is the largest thing there is to take: everything of a company in one place.
begin;
\ir _fixtures.psql
select no_plan();

create function pg_temp.act(p_user uuid, p_door text, p_action text, p_args jsonb default '{}') returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  execute format('select public.%I($1, ''198.51.100.81'', $2, $3)', p_door) into v_out using v_session, p_action, p_args;
  perform set_config('role', 'none', true);
  return coalesce(v_out, '{}'::jsonb);
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', coalesce(nullif(v_hint, ''), v_state || ' ' || sqlerrm));
end;
$$;
create function pg_temp.svc(p_sql text) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_out jsonb;
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  execute p_sql into v_out;
  perform set_config('role', 'none', true);
  return v_out;
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
end;
$$;
-- One question straight to the database, with the sign-in of a person as the browser holds it.
create function pg_temp.direct(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return coalesce(v, 'nothing');
exception when others then
  perform set_config('role', 'none', true);
  return 'refused ' || sqlstate;
end;
$$;

-- A download of the first company, ready, with one zip.
select app.auth_store_password(id, 'Right-pass-1') from public.staff_profiles where id in (:a_owner, :b_owner);
create temp table d as select (pg_temp.act(:a_owner, 'company_download_action', 'ask', '{"password": "Right-pass-1"}') ->> 'id')::uuid as id;
create temp table s as select pg_temp.svc(format('select public.report_file_start(%L)', id)) as v from d;
create temp table z as select :tenant_a || '/' || id || '-1.zip' as path from d;
insert into storage.objects (bucket_id, name) select 'report-files', path from z;
create temp table r as
select pg_temp.svc(format('select public.company_download_step(%L, ''part'', %L)', d.id, jsonb_build_object('part', 1, 'path', z.path, 'bytes', 1000,
  'rows', (select sum((l ->> 'count')::bigint) from jsonb_array_elements(s.v -> 'lists') l), 'files', (s.v -> 'files' ->> 'count')::int + (s.v -> 'staff_photos' ->> 'count')::int))) as v from d, s, z;
select is(v ->> 'outcome', 'ready', 'the first company has a download that is ready') from r;
select is(pg_temp.act(:a_owner, 'company_download_action', 'open', jsonb_build_object('id', id, 'part', 1)) ->> 'path', path, 'and its Super Admin opens it') from d, z;

-- The Super Admin of the other company, who has every right there is.
select is(pg_temp.act(:b_owner, 'company_download_action', 'open', jsonb_build_object('id', id, 'part', 1)) ->> 'error', 'not_found', 'the other company cannot open it') from d;
select is(pg_temp.act(:b_owner, 'reports_action', 'open_file', jsonb_build_object('id', id)) ->> 'error', 'not_found', 'nor as a report file') from d;
select is(pg_temp.act(:a_owner, 'reports_action', 'open_file', jsonb_build_object('id', id)) ->> 'error', 'not_found', 'and the report door is no way around the rules of a download') from d;
select is(pg_temp.direct(:b_owner, format('select string_agg(id::text, '','') from public.export_jobs where id = %L or tenant_id = %L', id, :tenant_a)), 'nothing', 'nor see the record of it') from d;
select is(pg_temp.direct(:b_owner, 'select jsonb_array_length(public.company_downloads() -> ''downloads'')::text'), '0', 'nor find it on the page');
select is(pg_temp.direct(p.id, $$ select count(*)::text from storage.objects where bucket_id = 'report-files' $$), '0', 'nobody lists the store of downloads: ' || p.n)
from (values (:a_owner::uuid, 'its own Super Admin'), (:b_owner::uuid, 'the other company')) p(id, n);
select is((select string_agg(f, ', ') from d, unnest(array[
    format('select public.company_download_step(%L, ''pause'')::text', d.id),
    format('select public.company_download_action(gen_random_uuid(), ''198.51.100.81'', ''open'', %L)::text', jsonb_build_object('id', d.id, 'part', 1)),
    format('select public.report_file_start(%L)::text', d.id),
    format('select app.company_export_copy(%L, %L)::text', d.id, :tenant_a),
    'select count(*)::text from app.report_file_parts', 'select count(*)::text from app.report_file_rows', 'select count(*)::text from app.report_file_runs']) f
  where pg_temp.direct(:b_owner, f) <> 'refused 42501'), null, 'no inner step of a download answers a browser');

-- What the other company asks for itself holds nothing of the first.
create temp table o as select (pg_temp.act(:b_owner, 'company_download_action', 'ask', jsonb_build_object('password', 'Right-pass-1', 'tenant_id', :tenant_a, 'id', id)) ->> 'id')::uuid as id from d;
create temp table t as select pg_temp.svc(format('select public.report_file_start(%L)', id)) as v from o;
select is(t.v ->> 'tenant_id', :tenant_b::text, 'the other company asks for its own download, whatever company it names') from t;
select ok((select sum(jsonb_array_length(f.rows)) > 100 from app.report_file_rows f, o where f.export_id = o.id), 'which holds its rows');
create temp table ids as
select :tenant_a::text as x union all select id::text from public.customers where tenant_id = :tenant_a union all select id::text from public.jobs where tenant_id = :tenant_a
union all select id::text from public.staff_profiles where tenant_id = :tenant_a union all select id::text from public.branches where tenant_id = :tenant_a;
select is((select count(*) from app.report_file_rows f, o where f.export_id = o.id and f.rows::text ~ (select string_agg(x, '|') from ids)), 0::bigint,
  'and names no customer, order, person or location of the first');
select is(pg_temp.svc(format('select public.company_download_step(%L, ''part'', %L)', o.id, jsonb_build_object('part', 1, 'path', z.path, 'bytes', 1000, 'rows', 1, 'files', 0))) ->> 'error',
  'value_invalid', 'a zip of the first company never becomes a part of it') from o, z;

-- The photo of a customer on the booking page.
select is((select string_agg(f, ', ') from unnest(array['select public.booking_photo_start(''x'', ''198.51.100.81'', gen_random_uuid())::text',
    'select public.booking_photo_saved(''x'', gen_random_uuid(), 10)::text', 'select public.booking_photo_dropped(''x'', gen_random_uuid())::text',
    'select count(*)::text from booking_private.photos', 'select count(*)::text from booking_private.sessions']) f
  where pg_temp.direct(:b_owner, f) <> 'refused 42501'), null, 'the doors for a customer''s photo do not answer a browser');
select is((select string_agg(p.proname, ', ') from pg_proc p where p.pronamespace in ('public'::regnamespace, 'app'::regnamespace) and p.proname ~ '^(company_export|company_download_|booking_photo|is_customer_photo)'
    and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), null, 'and no other step of the two is open to one');

select * from finish();
rollback;
