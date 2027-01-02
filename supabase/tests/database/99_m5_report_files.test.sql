-- M5: downloads as private files made in the background (docs/reports.md section 3, DL-5820 to DL-5829).
-- Covers: who may ask; the file's rows, total and count against the screen; the location, money and
-- colleague limits inside the file; the file made with the asker's own live session; a file with a
-- missing row is refused; the 24-hour link, only for the asker, checked again at every opening;
-- the audit trail; retries and clean-up; the private bucket; two-company separation.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();

\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
\set ip '''198.51.100.80''::inet'

-- The page's server step, as this person: the answer, or the rule key.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v_out := public.reports_action(v_session, '198.51.100.80', p_action, p_args);
  perform set_config('role', 'none', true);
  return v_out || jsonb_build_object('session', v_session);
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
end;
$$;
-- The background step: the server key and nobody signed in.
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
create function pg_temp.ask(p_user uuid, p_key text, p_filters jsonb, p_format text default 'xlsx') returns jsonb
language sql as $$ select pg_temp.door(p_user, 'download', jsonb_build_object('key', p_key, 'format', p_format, 'filters',
  jsonb_build_object('from', app.tenant_today('d1000000-0000-4000-8000-000000000000') - 20, 'to', app.tenant_today('d1000000-0000-4000-8000-000000000000') - 1) || p_filters)) $$;
create function pg_temp.start(p_id text) returns jsonb language sql as $$ select pg_temp.svc(format('select public.report_file_start(%L)', p_id)) $$;
create function pg_temp.rows(p_id text, p_section int, p_chunk int) returns jsonb language sql as $$ select pg_temp.svc(format('select public.report_file_chunk(%L, %L, %L)', p_id, p_section, p_chunk)) $$;
create function pg_temp.done(p_id text, p_rows int, p_path text) returns jsonb language sql as $$ select pg_temp.svc(format('select public.report_file_done(%L, %L, %L)', p_id, p_rows, p_path)) $$;
create function pg_temp.open(p_user uuid, p_id text) returns jsonb language sql as $$ select pg_temp.door(p_user, 'open_file', jsonb_build_object('id', p_id)) $$;
create function pg_temp.status(p_id text) returns text language sql as $$ select status from public.export_jobs where id = p_id::uuid $$;
create function pg_temp.path(p_id text, p_ext text default 'xlsx') returns text language sql as $$ select 'd1000000-0000-4000-8000-000000000000/' || p_id || '.' || p_ext $$;
create function pg_temp.grant_key(p_user uuid, p_key text, p_on boolean) returns void
language plpgsql as $$
declare v_role uuid := (select role_id from public.staff_profiles where id = p_user);
begin
  update public.role_permissions set is_granted = p_on where role_id = v_role and permission_key = p_key;
  if not found then
    insert into public.role_permissions (tenant_id, role_id, permission_key, is_granted, created_by)
    select tenant_id, v_role, p_key, p_on, 'd1c00000-0000-4000-8000-000000000001' from public.staff_profiles where id = p_user;
  end if;
end;
$$;
create function pg_temp.role_of(p_user uuid) returns uuid language sql as $$ select role_id from public.staff_profiles where id = p_user $$;

-- ======================================================================== who may ask
select is(pg_temp.ask(:a_manager, 'collections', :parent) ->> 'error', 'not_allowed', 'without "Export data": no file, although the report opens');
select is(pg_temp.ask(:a_reception, 'job_sheet', '{}') ->> 'error', 'not_allowed', 'the order desk prints the daily order list, and downloads it only with "Export data"');
select is(pg_temp.ask(:a_owner, 'no_such_report', :parent) ->> 'error', 'not_allowed', 'an unknown report is refused');
select is(pg_temp.ask(:a_owner, 'collections', :parent, 'exe') ->> 'error', 'value_invalid', 'and an unknown kind of file');
select is(pg_temp.ask(:a_owner, 'collections', '{"branch_id": "e2b00000-0000-4000-8000-000000000001"}') ->> 'error', 'not_allowed', 'and another company''s location');
select is(pg_temp.svc('select public.reports_action(gen_random_uuid(), ''198.51.100.80'', ''download'', ''{}'')') ->> 'error' like '42501%', true, 'and a person who is not signed in');

-- ======================================================================== made in the background
create temp table a as select pg_temp.ask(:a_owner, 'collections', :parent) as v;
select is(v ->> 'status', 'queued', 'asking makes a record, not the file') from a;
select is(pg_temp.open(:a_owner, v ->> 'id') ->> 'error', 'not_ready', 'there is nothing to open yet') from a;
create temp table s as select pg_temp.start(a.v ->> 'id') as v from a;
create temp table scr as select pg_temp.run(:a_owner, 'collections', :parent, 1, 200) as v;
select is(pg_temp.status(v ->> 'id'), 'preparing', 'the background step takes it') from a;
select is(s.v -> 'sections' -> 0 -> 'columns', scr.v -> 'columns', 'the file has the columns of the screen') from s, scr;
select is(s.v -> 'sections' -> 0 -> 'totals', scr.v -> 'totals', 'and its total row') from s, scr;
select is(s.v -> 'sections' -> 0 ->> 'count', scr.v ->> 'count', 'and its true row count') from s, scr;
select is(pg_temp.rows(a.v ->> 'id', 0, 0), scr.v -> 'rows', 'and its rows, in the same order') from a, scr;
select is(s.v ->> 'company', (select coalesce(display_name, legal_name) from public.tenants where id = :tenant_a), 'the company name is on top') from s;
select is(s.v ->> 'asked_by', (select full_name from public.staff_profiles where id = :a_owner), 'with who asked') from s;
select is(s.v -> 'filters' -> 'branches', (select jsonb_build_array(name) from public.branches where id = :a_branch_parent), 'and the location by name') from s;
select ok(s.v -> 'settings' ?& array['currency_code', 'time_zone', 'date_format', 'time_format', 'number_format', 'branch_label_singular', 'customer_label_singular'],
  'and the company''s formats and words') from s;
select ok(not (s.v::text like '%session%'), 'the asker''s session is not in the answer') from s;

-- The bills that are not even, as files: the same rows and total as on the screen, for these locations only.
savepoint s;
set constraints all immediate;
alter table public.payments disable trigger user;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, corrects_payment_id, reason, business_date, request_key, created_by)
select tenant_id, branch_id, job_id, bill_id, 'correction_plus', payment_mode_id, is_cash_like, 35, collected_by_staff_id, true, id, 'Paid more', business_date, gen_random_uuid(), created_by
from public.payments where id = 'd1fc0000-0000-4000-8000-000000000002';
alter table public.payments enable trigger user;
create temp table due as select k, pg_temp.ask(:a_owner, k, :parent) as v, pg_temp.run(:a_owner, k, :parent, 1, 200) as scr from unnest(array['balance_due', 'give_back']) k;
create temp table dues as select k, scr, v, pg_temp.start(v ->> 'id') as s from due;
select ok((scr ->> 'count')::int > 0, 'there is something in it: ' || k) from due;
select is(jsonb_build_array(s -> 'sections' -> 0 -> 'totals', s -> 'sections' -> 0 -> 'count', pg_temp.rows(v ->> 'id', 0, 0)),
  jsonb_build_array(scr -> 'totals', scr -> 'count', scr -> 'rows'), 'the file and the screen are the same: ' || k) from dues;
rollback to s;

-- The typed reasons of a close end the file when the person may no longer see that close.
savepoint s;
select pg_temp.grant_key(:a_cashier, 'insights.export_data', true);
create function pg_temp.rights(p_user uuid, p_key text) returns jsonb language plpgsql as $$ begin perform pg_temp.login_as(p_user); return app.report_file_rights(p_key); end $$;
create temp table rs as select pg_temp.rights(:a_cashier, 'day_end') as v;
select ok((select v -> 'areas' -> 'closes' ? 'd1b00000-0000-4000-8000-000000000001' from rs), 'a file of the Day-end summary remembers whose closes could be read');
select pg_temp.grant_key(:a_cashier, k, false) from unnest(array['money.close_day', 'money.view_all_cash', 'money.receive_handover']) k;
select ok(not app.report_rights_hold((select v from rs), pg_temp.rights(:a_cashier, 'day_end')), 'and ends when they may not any more');
rollback to s;

-- One row in each piece: every row is in exactly one piece, in order.
create or replace function app.report_chunk_rows() returns integer language sql immutable set search_path = '' as 'select 2';
create temp table p as select pg_temp.ask(:a_owner, 'collections', :parent, 'csv') as v;
create temp table ps as select pg_temp.start(p.v ->> 'id') as v from p;
select is((ps.v -> 'sections' -> 0 ->> 'chunks')::int, ceil((scr.v ->> 'count')::numeric / 2)::int, 'a large report comes in pieces') from ps, scr;
select is((select jsonb_agg(r order by c, n) from p, ps, generate_series(0, (ps.v -> 'sections' -> 0 ->> 'chunks')::int - 1) c,
                  lateral jsonb_array_elements(pg_temp.rows(p.v ->> 'id', 0, c)) with ordinality e(r, n)), scr.v -> 'rows', 'which add up to the whole') from scr;
create or replace function app.report_chunk_rows() returns integer language sql immutable set search_path = '' as 'select 1000';

-- ======================================================================== never an incomplete file
select is(pg_temp.done(p.v ->> 'id', (scr.v ->> 'count')::int - 1, pg_temp.path(p.v ->> 'id', 'csv')) ->> 'error', 'rows_missing', 'a file with a row missing is not given out') from p, scr;
select is(pg_temp.done(p.v ->> 'id', (scr.v ->> 'count')::int, 'e2000000-0000-4000-8000-000000000000/x.csv') ->> 'error', 'value_invalid', 'nor one stored anywhere else') from p, scr;
select is(pg_temp.done(p.v ->> 'id', (scr.v ->> 'count')::int, pg_temp.path(p.v ->> 'id', 'csv')) ->> 'error', 'not_stored', 'nor one that is not in the private store') from p, scr;
insert into storage.objects (bucket_id, name) select 'report-files', pg_temp.path(v ->> 'id', 'csv') from p union all select 'report-files', pg_temp.path(v ->> 'id') from a;
select is(pg_temp.done(p.v ->> 'id', (scr.v ->> 'count')::int, pg_temp.path(p.v ->> 'id', 'csv')) ->> 'ok', 'true', 'the complete file is') from p, scr;
select is(pg_temp.done(a.v ->> 'id', (scr.v ->> 'count')::int, pg_temp.path(a.v ->> 'id')) ->> 'ok', 'true', 'and the first one') from a, scr;
select is(pg_temp.status(v ->> 'id'), 'ready', 'then it is ready') from a;
select is((select row_count from public.export_jobs where id = (a.v ->> 'id')::uuid), (scr.v ->> 'count')::int, 'the record shows how many rows it holds') from a, scr;
select is((select count(*) from app.report_file_rows), 0::bigint, 'the working copy is gone');
select ok((select expires_at <= ready_at + interval '24 hours' from public.export_jobs where id = (v ->> 'id')::uuid), 'the link ends within 24 hours') from a;
select is((select count(*) from public.notifications where event_key = 'insights.file_ready'), 0::bigint, 'a file made at once needs no notice');

-- ======================================================================== opening it
create temp table o as select pg_temp.open(:a_owner, a.v ->> 'id') as v from a;
select is(o.v ->> 'path', pg_temp.path(a.v ->> 'id'), 'the asker opens it') from o, a;
select is((select count(*) from public.activity_log where action = 'insights.report.exported' and record_id = (a.v ->> 'id')::uuid), 1::bigint, 'every opening is in the audit trail') from a;
select is((select new_values ->> 'report' || ' ' || (new_values ->> 'format') || ' ' || (new_values ->> 'rows') from public.activity_log where action = 'insights.report.exported' and record_id = (a.v ->> 'id')::uuid),
  'collections xlsx ' || (scr.v ->> 'count'), 'with the report, the kind of file and the rows') from a, scr;
select is((select created_by from public.activity_log where action = 'insights.report.exported' and record_id = (a.v ->> 'id')::uuid), :a_owner::uuid, 'and who') from a;
select is(pg_temp.open(:a_manager, v ->> 'id') ->> 'error', 'not_found', 'nobody else opens it') from a;
select is(pg_temp.open(:b_owner, v ->> 'id') ->> 'error', 'not_found', 'nor another company') from a;
select is(pg_temp.open(:a_owner, 'not-an-id') ->> 'error', 'value_invalid', 'a wrong address is refused');

-- ======================================================================== limits inside the file
select pg_temp.grant_key(:a_cashier, 'insights.export_data', true);
create temp table c as select pg_temp.ask(:a_cashier, 'collections', '{}') as v;
create temp table cs as select pg_temp.start(c.v ->> 'id') as v from c;
create temp table cscr as select pg_temp.run(:a_cashier, 'collections', '{}', 1, 200) as v;
select is(pg_temp.rows(c.v ->> 'id', 0, 0), cscr.v -> 'rows', 'a person limited to one location gets that location''s rows and colleague names only, as on screen') from c, cscr;
select ok(not pg_temp.rows(c.v ->> 'id', 0, 0)::text like '%LS-950005%', 'no row of the other location') from c;
insert into storage.objects (bucket_id, name) select 'report-files', pg_temp.path(v ->> 'id') from c;
select is(pg_temp.done(c.v ->> 'id', (cscr.v ->> 'count')::int, pg_temp.path(c.v ->> 'id')) ->> 'ok', 'true', 'it is made') from c, cscr;
select is(pg_temp.open(:a_cashier, v ->> 'id') ->> 'error', null, 'and opens') from c;
select pg_temp.grant_key(:a_cashier, 'insights.export_data', false);
select is(pg_temp.open(:a_cashier, v ->> 'id') ->> 'error', 'not_allowed', '"Export data" taken away: the link stops at once') from c;
select pg_temp.grant_key(:a_cashier, 'insights.export_data', true);
delete from public.staff_branches where staff_id = :a_cashier;
insert into public.staff_branches (tenant_id, staff_id, branch_id, created_by) values (:tenant_a, :a_cashier, :a_branch_child, :a_owner);
select is(pg_temp.open(:a_cashier, v ->> 'id') ->> 'error', 'not_allowed', 'moved to another location: the old location''s file stops too') from c;

-- The right is checked again when the file is made.
create temp table r as select pg_temp.ask(:a_cashier, 'collections', '{}') as v;
select pg_temp.grant_key(:a_cashier, 'insights.view_money_reports', false);
select is(pg_temp.start(v ->> 'id') ->> 'error', 'not_allowed', 'a right taken away before the file is made: no file') from r;
select is(pg_temp.status(v ->> 'id'), 'failed', 'and the record says it failed') from r;
select is((select count(*) from app.report_file_rows), 0::bigint, 'nothing was read');

-- Signed out before it was made.
create temp table q as select pg_temp.ask(:a_owner, 'collections', :parent) as v;
update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out' where session_id = (select (v ->> 'session')::uuid from q);
select is(pg_temp.start(v ->> 'id') ->> 'error', 'signed_out', 'signing out before the file is made stops it') from q;
select is((select status || ' ' || error from public.export_jobs where id = (v ->> 'id')::uuid), 'failed signed_out', 'and says why') from q;

-- ======================================================================== other shapes
create temp table m as select pg_temp.ask(:a_owner, 'customer_360', jsonb_build_object('customer_id', :c1), 'pdf') as v;
create temp table ms as select pg_temp.start(m.v ->> 'id') as v from m;
select cmp_ok(jsonb_array_length(v -> 'sections'), '>', 5, 'one customer: every small table is a part of the file') from ms;
select is((select sum(jsonb_array_length(pg_temp.rows(m.v ->> 'id', (n - 1)::int, 0))) from m, ms, jsonb_array_elements(ms.v -> 'sections') with ordinality s(x, n)),
  (select sum((x ->> 'count')::int) from ms, jsonb_array_elements(ms.v -> 'sections') x), 'with every row');
create temp table pt as select pg_temp.ask(:a_owner, 'points', '{}', 'csv') as v;
select ok(pg_temp.start(v ->> 'id') -> 'payload' ? 'totals', 'the points report hands over its own figures') from pt;
select is(pg_temp.ask(:a_owner, 'customer_360', jsonb_build_object('customer_id', :b_customer), 'pdf') ->> 'error', 'not_allowed', 'another company''s customer is refused');
create temp table dy as select pg_temp.ask(:a_owner, 'job_sheet', :parent, 'pdf') as v;
select isnt(v ->> 'id', null, 'the daily order list is a file too') from dy;

-- An own report over all time: the dates kept with the request still mean all time when it is made.
create temp table ow as select pg_temp.door(:a_owner, 'save_own', '{"name": "All orders", "base": "jobs", "columns": ["job_number"], "filters": {"period": "all"}}') as v;
create temp table oq as select pg_temp.door(:a_owner, 'download', jsonb_build_object('key', 'own_report', 'format', 'csv', 'filters', jsonb_build_object('saved_report_id', ow.v ->> 'id'))) as v from ow;
create temp table os as select pg_temp.start(oq.v ->> 'id') as v from oq;
select is(os.v ->> 'own_name', 'All orders', 'an own report over all time is made') from os;
select is(os.v -> 'sections' -> 0 ->> 'count', pg_temp.read_as(:a_owner, format('select public.own_report_run(%L)', ow.v ->> 'id')) ->> 'count', 'with every row of the screen') from os, ow;
select pg_temp.svc(format('select public.report_file_fail(%L, %L)', v ->> 'id', 'failed')) from oq;

-- ======================================================================== waiting, retries, clean-up
select isnt(pg_temp.ask(:a_owner, 'leads', '{}') ->> 'id', null, 'another one');
create temp table w as select pg_temp.ask(:a_owner, 'collections', :parent) as v;
select is(w.v ->> 'error', null, 'five files may wait at once') from w;
select is(pg_temp.ask(:a_owner, 'collections', :parent) ->> 'error', 'too_many', 'a sixth waits its turn');
select ok(not (pg_temp.svc('select public.report_files_due(10)') -> 'make') @> jsonb_build_array(w.v ->> 'id'), 'the scheduled run leaves a new request to the page that asked') from w;
update app.report_file_runs set queued_at = now() - interval '1 minute' where export_id = (select (v ->> 'id')::uuid from w);
select ok((pg_temp.svc('select public.report_files_due(10)') -> 'make') @> jsonb_build_array(w.v ->> 'id'), 'and takes it when that page did not finish') from w;
create temp table w1 as select pg_temp.start(w.v ->> 'id') as v from w;
select is(pg_temp.start(w.v ->> 'id') ->> 'error', 'busy', 'two runs never make the same file') from w;
update app.report_file_runs set claimed_at = now() - interval '7 minutes', queued_at = now() - interval '8 minutes' where export_id = (select (v ->> 'id')::uuid from w);
select ok((pg_temp.svc('select public.report_files_due(10)') -> 'make') @> jsonb_build_array(w.v ->> 'id'), 'a run that died is taken up again') from w;
select is(pg_temp.start(w.v ->> 'id') ->> 'error', null, 'and starts over') from w;
insert into storage.objects (bucket_id, name) select 'report-files', pg_temp.path(v ->> 'id') from w;
select is(pg_temp.done(w.v ->> 'id', (scr.v ->> 'count')::int, pg_temp.path(w.v ->> 'id')) ->> 'ok', 'true', 'and finishes') from w, scr;
select is((select count(*) from public.notifications where event_key = 'insights.file_ready' and recipient_staff_id = :a_owner), 1::bigint, 'the asker who had to wait is told');
select is((select link_path from public.notifications where event_key = 'insights.file_ready'), '/reports/files', 'with the way to it');
update app.report_file_runs set attempts = 3, claimed_at = now() - interval '7 minutes', queued_at = now() - interval '1 hour' where export_id = (select (v ->> 'id')::uuid from m);
select ok(not (pg_temp.svc('select public.report_files_due(10)') -> 'make') @> jsonb_build_array(m.v ->> 'id'), 'after three tries it stops') from m;
select is(pg_temp.status(v ->> 'id'), 'failed', 'and says so') from m;

-- 24 hours later.
alter table public.export_jobs disable trigger user;
update public.export_jobs set ready_at = now() - interval '25 hours', expires_at = now() - interval '1 hour' where id = (select (v ->> 'id')::uuid from a);
alter table public.export_jobs enable trigger user;
select is(pg_temp.open(:a_owner, v ->> 'id') ->> 'error', 'link_ended', 'after 24 hours the link does not open') from a;
select ok((pg_temp.svc('select public.report_files_due(10)') -> 'remove') @> jsonb_build_array(jsonb_build_object('id', a.v ->> 'id', 'paths', jsonb_build_array(pg_temp.path(a.v ->> 'id')))), 'and the file is on the list to remove') from a;
select is(pg_temp.svc(format('select public.report_file_removed(%L)', v ->> 'id')) ->> 'error', 'still_stored', 'it is not called removed while it is still there') from a;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'report-files' and name = (select pg_temp.path(v ->> 'id') from a);
select is(pg_temp.svc(format('select public.report_file_removed(%L)', v ->> 'id')) ->> 'ok', 'true', 'removed') from a;
select is(pg_temp.status(v ->> 'id'), 'expired', 'the record stays, as ended') from a;

-- ======================================================================== my files
create temp table l as select pg_temp.read_as(:a_owner, 'select public.report_files()') as v;
select cmp_ok(jsonb_array_length(v), '>=', 5, 'the asker sees their own files') from l;
select ok(not (v::text like '%report-files%' or v::text like '%.xlsx%'), 'never where they are stored') from l;
select is(pg_temp.read_as(:b_owner, 'select public.report_files()') @> (select jsonb_build_array(jsonb_build_object('id', v ->> 'id')) from a), false, 'another company sees none of them');
select is(pg_temp.read_as(:a_manager, 'select public.report_files()'), '[]'::jsonb, 'nor a colleague');

-- ======================================================================== nobody else gets near
select is((select public from storage.buckets where id = 'report-files'), false, 'the store is private');
select is((select count(*) from pg_policies where schemaname = 'storage' and (coalesce(qual, '') || coalesce(with_check, '')) like '%report-files%'), 0::bigint, 'no signed-in person reads it directly');
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok('select public.report_file_start(gen_random_uuid())', '42501', null, 'the background steps are not for people');
select throws_ok('select public.reports_action(gen_random_uuid(), null, ''download'', ''{}'')', '42501', null, 'nor is the server step');
select throws_ok('select * from app.report_file_rows', '42501', null, 'nor the working copy');
reset role;

-- The one-time key: the same press twice makes one file.
create function pg_temp.keyed(p_user uuid, p_key text) returns jsonb
language plpgsql as $$
declare v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('role', 'service_role', true);
  v_out := public.keyed_action('reports_action', v_session, '198.51.100.80', 'download', '{"key": "leads", "format": "csv", "filters": {}}', p_key);
  perform set_config('role', 'none', true);
  return v_out;
end;
$$;
delete from app.report_file_runs;
select is(pg_temp.keyed(:b_owner, 'd1fe0000-0000-4000-8000-000000000001') ->> 'id', pg_temp.keyed(:b_owner, 'd1fe0000-0000-4000-8000-000000000001') ->> 'id', 'pressing twice makes one file');

-- ======================================================================== the shared save door
-- The one-time-key door was changed to let the files through. Every door it had is still open.
select is_empty($$ select d from unnest(array['access_action', 'admin_action', 'ai_connector_action', 'announcements_action', 'booking_action',
    'branch_hours_action', 'complaint_photos_action', 'complaints_action', 'dashboard_action', 'delay_alerts_action', 'driver_pay_action',
    'earnings_action', 'field_action', 'field_extras_action', 'incentive_calculator_action', 'jobs_action', 'leads_action', 'locate_action',
    'memberships_action', 'messaging_action', 'offers_action', 'offline_action', 'order_uploads_action', 'points_action', 'referrals_action',
    'retention_action', 'sms_options_action', 'staff_documents_action', 'vouchers_action', 'setup_wizard_mark', 'auto_close_action',
    'owner_handover_action', 'reports_action']) d
  where not exists (select 1 from pg_proc p where p.proname = 'keyed_action' and p.pronamespace = 'public'::regnamespace
                    and position(quote_literal(d) in p.prosrc) > 0) $$,
  'every save that had a one-time key still has one');

-- ======================================================================== after the review
-- A made file, ready to be opened.
create function pg_temp.made(p_user uuid, p_key text, p_filters jsonb, p_format text default 'csv') returns text language plpgsql as $$
declare v_id text := pg_temp.ask(p_user, p_key, p_filters, p_format) ->> 'id'; v jsonb; n int;
begin
  v := pg_temp.start(v_id);
  n := (select coalesce(row_total, 0) from app.report_file_runs where export_id = v_id::uuid);
  insert into storage.objects (bucket_id, name) values ('report-files', pg_temp.path(v_id, p_format)) on conflict do nothing;
  v := pg_temp.done(v_id, n, pg_temp.path(v_id, p_format));
  if v ? 'error' then raise exception 'not made: %', v; end if;
  return v_id;
end $$;
create function pg_temp.save(p_user uuid, p_args jsonb) returns text language sql as $$ select coalesce(x ->> 'id', x ->> 'error') from pg_temp.door(p_user, 'save_own', p_args) x $$;

-- An own report changed after its file was made.
savepoint s;
select pg_temp.grant_key(:a_cashier, k, true) from unnest(array['insights.export_data', 'insights.view_reports', 'insights.view_money_reports', 'earnings.mark_settled', 'jobs.view_queue']) k;
select pg_temp.save(:a_cashier, '{"name": "Pay lines", "base": "incentive_lines", "columns": ["day", "person", "amount"]}') as rid \gset
select pg_temp.made(:a_cashier, 'own_report', jsonb_build_object('saved_report_id', :'rid')) as fid \gset
select ok(pg_temp.open(:a_cashier, :'fid') ? 'path', 'the file of an own report opens');
select pg_temp.grant_key(:a_cashier, 'earnings.mark_settled', false), pg_temp.grant_key(:a_cashier, 'earnings.approve', false);
select pg_temp.save(:a_cashier, jsonb_build_object('id', :'rid', 'name', 'Pay lines', 'base', 'jobs', 'columns', '["job_number"]'::jsonb)) is not null as x \gset
select is(pg_temp.open(:a_cashier, :'fid') ->> 'error', 'not_allowed', 'pay taken away and the report turned into one about orders: the old file with pay stays closed');
rollback to s;

-- A part of HomeDesk switched off at a location after the file was made, or before.
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.export_data', 'insights.view_reports', 'insights.view_money_reports', 'jobs.manage_complaints', 'customers.view']) k;
create temp table fo as
select 'collections' as what, 'money' as area, pg_temp.made(:a_manager, 'collections', :parent) as id
union all select 'jobs_by_workspace', 'money', pg_temp.made(:a_manager, 'jobs_by_workspace', :parent)
union all select 'customer_360', 'money', pg_temp.made(:a_manager, 'customer_360', jsonb_build_object('customer_id', :c1))
union all select 'jobs_by_stage', 'jobs', pg_temp.made(:a_manager, 'jobs_by_stage', :parent)
union all select 'redo_complaints', 'jobs', pg_temp.made(:a_manager, 'redo_complaints', :parent)
union all select 'points', 'loyalty', pg_temp.made(:a_manager, 'points', :parent);
select ok(pg_temp.open(:a_manager, id) ? 'path', what || ': opens') from fo;
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_parent, 'money');
select is(pg_temp.open(:a_manager, id) ->> 'error', case when area = 'money' then 'not_allowed' end, 'Money off at the location: ' || what || case when area = 'money' then ' closes' else ' still opens' end) from fo;
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) select :tenant_a, :a_manager, :a_branch_parent, a from unnest(array['jobs', 'loyalty']) a;
select is(pg_temp.open(:a_manager, id) ->> 'error', 'not_allowed', 'Orders and Loyalty off too: ' || what || ' closes') from fo where area <> 'money';
rollback to s;
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.export_data', 'insights.view_reports', 'insights.view_money_reports']) k;
select pg_temp.ask(:a_manager, 'collections', :parent) ->> 'id' as f1 \gset
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_parent, 'money');
select is(pg_temp.ask(:a_manager, 'collections', :parent) ->> 'error', 'not_allowed', 'Money off: the file cannot be asked for');
select is(pg_temp.start(:'f1') ->> 'error', 'not_allowed', 'and one asked for just before is not made');
rollback to s;

-- The month-end statement (M6): the file holds what the page holds, and ends with its reader's right to
-- staff pay, and when the Owner hides "what is left".
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.export_data', 'insights.view_reports', 'insights.view_money_reports', 'earnings.mark_settled', 'earnings.settle_driver_payouts']) k;
select pg_temp.ask(:a_manager, 'month_statement', :parent) ->> 'id' as m0 \gset
create temp table mst as select pg_temp.start(:'m0') -> 'payload' as f, pg_temp.read_as(:a_manager, format('select public.report_month_statement(%L, %L, %L)', app.tenant_today(:tenant_a) - 20, app.tenant_today(:tenant_a) - 1, :a_branch_parent)) as p;
select is(f - 'server_time', p - 'server_time', 'month-end statement: the file and the page hold the same') from mst;
select isnt(f #>> '{left,amount}', null, 'with what is left') from mst;
select pg_temp.made(:a_manager, 'month_statement', :parent) as m1 \gset
select ok(pg_temp.open(:a_manager, :'m1') ? 'path', 'it opens');
savepoint t;
select pg_temp.grant_key(:a_manager, 'earnings.settle_driver_payouts', false);
select is(pg_temp.open(:a_manager, :'m1') ->> 'error', 'not_allowed', 'the right to driver pay taken away: it stays closed');
rollback to t;
select pg_temp.grant_key(:a_manager, k, false) from (select distinct permission_key as k from public.role_permissions where permission_key like 'earnings.%' and permission_key <> 'earnings.settle_driver_payouts') x;
select is(pg_temp.open(:a_manager, :'m1') ->> 'error', 'not_allowed', 'the right to incentives too');
rollback to t;
update public.tenant_settings set is_month_left_shown = false where tenant_id = :tenant_a;
select is(pg_temp.open(:a_manager, :'m1') ->> 'error', 'not_allowed', 'what is left was hidden: a file that has it stays closed');
select ok(pg_temp.open(:a_manager, pg_temp.made(:a_manager, 'month_statement', :parent)) ? 'path', 'one made after that opens');
select ok(pg_temp.open(:a_manager, pg_temp.made(:a_manager, 'collections', :parent)) ? 'path', 'other reports are not touched');
rollback to s;

-- One report given to a person, with and without its Download.
savepoint s;
select pg_temp.grant_key(:a_reception, 'reports.points.view', true);
select is(pg_temp.ask(:a_reception, 'points', :parent) ->> 'error', 'not_allowed', 'View for one report is not Download');
select pg_temp.grant_key(:a_reception, 'reports.points.export', true);
select pg_temp.made(:a_reception, 'points', :parent) as f2 \gset
select ok(pg_temp.open(:a_reception, :'f2') ? 'path', 'with its Download the file is made and opens');
select is(pg_temp.ask(:a_reception, 'vouchers', :parent) ->> 'error', 'not_allowed', 'of that report only');
select pg_temp.grant_key(:a_reception, 'reports.points.export', false);
select is(pg_temp.open(:a_reception, :'f2') ->> 'error', 'not_allowed', 'and Download taken away closes it');
rollback to s;

-- A customer who is removed from the company.
savepoint s;
select pg_temp.made(:a_owner, 'customer_360', jsonb_build_object('customer_id', :c1)) as f3 \gset
select pg_temp.save(:a_owner, '{"name": "Contacts", "base": "customers", "columns": ["customer", "phone"]}') as rid2 \gset
select pg_temp.made(:a_owner, 'own_report', jsonb_build_object('saved_report_id', :'rid2')) as f4 \gset
select pg_temp.made(:a_owner, 'jobs_by_stage', :parent) as f5 \gset
select pg_temp.end_open_work(:c1);
select pg_temp.login_as(:a_owner);
set local role service_role;
select public.anonymise_customer(:c1, 'Asked to be removed', 'REMOVE') is not null as x \gset
reset role;
select is(pg_temp.open(:a_owner, f) ->> 'error', 'link_ended', 'a customer was removed: a file with customers in it ends at once') from unnest(array[:'f3', :'f4']) f;
select ok(pg_temp.open(:a_owner, :'f5') ? 'path', 'a file with counts only does not');
select ok(pg_temp.svc('select public.report_files_due(10)') -> 'remove' @> jsonb_build_array(jsonb_build_object('id', f)), 'and the next run takes it out of the store') from unnest(array[:'f3', :'f4']) f;
select ok(not pg_temp.svc('select public.report_files_due(10)') -> 'remove' @> jsonb_build_array(jsonb_build_object('id', :'f5')), 'only those');
select is((select x ->> 'status' from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.report_files()')) x where x ->> 'id' = :'f4'), 'expired', 'My files says it has ended');
select ok(pg_temp.open(:a_owner, pg_temp.made(:a_owner, 'own_report', jsonb_build_object('saved_report_id', :'rid2'))) ? 'path', 'a file made after that opens');
rollback to s;

-- What the store may be left with.
savepoint s;
select pg_temp.ask(:a_owner, 'leads', '{}') ->> 'id' as f6 \gset
select pg_temp.start(:'f6') ? 'error' as x \gset
insert into storage.objects (bucket_id, name, created_at, updated_at) values ('report-files', pg_temp.path(:'f6'), now() - interval '2 hours', now() - interval '2 hours');
select pg_temp.made(:a_owner, 'jobs_by_stage', :parent) as f7 \gset
update storage.objects set created_at = now() - interval '2 hours', updated_at = now() - interval '2 hours' where name = pg_temp.path(:'f7', 'csv');
select ok(pg_temp.svc('select public.report_files_due(10)') -> 'sweep' ? pg_temp.path(:'f6'), 'a stored file nobody finished is swept after an hour');
select ok(not pg_temp.svc('select public.report_files_due(10)') -> 'sweep' ? pg_temp.path(:'f7', 'csv'), 'a finished one is not');
select is(pg_temp.svc(format('select public.report_file_fail(%L, %L)', :'f7', 'failed')) ->> 'status', 'ready', 'a finished file cannot be failed afterwards, and the server is told it is ready');
rollback to s;

-- A sheet asked without a day is that day's, also when it is made after midnight.
select pg_temp.ask(:a_owner, 'job_sheet', :parent) ->> 'id' as f8 \gset
select is((select filters ->> 'day' from public.export_jobs where id = :'f8'),
  app.tenant_today(:tenant_a)::text, 'the day of the daily order list is written down when it is asked');

-- Many files of one company do not hold up another's.
savepoint s;
insert into public.export_jobs (id, tenant_id, kind, report_key, file_format, filters, request_key, created_by)
select ('0e000000-0000-4000-8000-00000000000' || i)::uuid, case when i = 9 then :tenant_b else :tenant_a end::uuid, 'report', 'leads', 'csv', '{}', gen_random_uuid(), case when i = 9 then :b_owner else :a_owner end::uuid
from generate_series(1, 9) i;
insert into app.report_file_runs (export_id, session_id, queued_at)
select ('0e000000-0000-4000-8000-00000000000' || i)::uuid, gen_random_uuid(), now() - interval '3 hours' + make_interval(mins => i) from generate_series(1, 9) i;
select ok(pg_temp.svc('select public.report_files_due(2)') -> 'make' ? '0e000000-0000-4000-8000-000000000009', 'the first two files made are of two companies');
rollback to s;

-- A removed own report is gone for the people it was shared with.
select pg_temp.save(:a_owner, jsonb_build_object('name', 'Shared once', 'base', 'jobs', 'columns', '["job_number"]'::jsonb, 'shared_role_ids', jsonb_build_array(pg_temp.role_of(:a_manager)))) as rid3 \gset
select pg_temp.grant_key(:a_manager, 'insights.view_reports', true);
select is(pg_temp.read_as(:a_manager, format('select to_jsonb(count(*)) from public.saved_reports where id = %L', :'rid3')), '1', 'shared: they can read it');
select pg_temp.door(:a_owner, 'remove_own', jsonb_build_object('id', :'rid3')) ? 'ok' as x \gset
select is(pg_temp.read_as(:a_manager, format('select to_jsonb(count(*)) from public.saved_reports where id = %L', :'rid3')), '0', 'removed: they cannot');

-- The alert of a ready file is one of the staff alerts a company can switch.
select results_eq($$ select push_default, placeholders from app.notification_catalogue() where event_key = 'insights.file_ready' $$, $$ values (false, array[]::text[]) $$, 'the alert is in the list, without push by default');

-- The records of files do not stop the removal of a company.
select pg_temp.ask(:a_owner, 'jobs', :parent) ->> 'id' as f9 \gset
select isnt((select count(*) from app.report_file_runs r join public.export_jobs e on e.id = r.export_id where e.tenant_id = :tenant_a), 0::bigint, 'the company has files');
set constraints all immediate;
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_a), 'and can be removed with them');
select is((select count(*) from app.report_file_runs r join public.export_jobs e on e.id = r.export_id where e.tenant_id = :tenant_a), 0::bigint, 'no record of a file is left');

select * from finish();
rollback;
