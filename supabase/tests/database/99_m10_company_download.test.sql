-- M10: the full company download (docs/reports.md section 6, DL-6400 to DL-6409).
-- Covers: every table and every private store is on one of the two lists; what never goes in; who may
-- ask and with which second proof; one moment, with counts equal to the database; nothing of another
-- company; numbered zips; a piece that is missing fails it all; the 24-hour link, only for the asker;
-- the audit trail and the notice to every Super Admin; the removal period; clean-up.
begin;
\ir _fixtures.psql
select no_plan();

\set ip '''198.51.100.81''::inet'
\set pass 'Right-pass-1'

create function pg_temp.door(p_user uuid, p_action text, p_args jsonb default '{}') returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v_out := public.company_download_action(coalesce((p_args ->> 'session')::uuid, v_session), '198.51.100.81', p_action, p_args - 'session');
  perform set_config('role', 'none', true);
  return v_out || jsonb_build_object('session', v_session);
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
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
create function pg_temp.mine(p_user uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.company_downloads();
  perform set_config('role', 'none', true);
  return v;
exception when others then
  perform set_config('role', 'none', true);
  return jsonb_build_object('error', sqlstate);
end;
$$;
create function pg_temp.ask(p_user uuid, p_pass text default 'Right-pass-1') returns jsonb language sql as $$ select pg_temp.door(p_user, 'ask', jsonb_build_object('password', p_pass)) $$;
create function pg_temp.start(p_id text) returns jsonb language sql as $$ select pg_temp.svc(format('select public.report_file_start(%L)', p_id)) $$;
create function pg_temp.step(p_id text, p_step text, p_args jsonb default '{}') returns jsonb language sql as $$ select pg_temp.svc(format('select public.company_download_step(%L, %L, %L)', p_id, p_step, p_args)) $$;
create function pg_temp.status(p_id text) returns text language sql as $$ select status from public.export_jobs where id = p_id::uuid $$;
create function pg_temp.path(p_id text, p_part int) returns text language sql as $$ select 'd1000000-0000-4000-8000-000000000000/' || p_id || '-' || p_part || '.zip' $$;
-- One stored zip, as the server reports it.
create function pg_temp.part(p_id text, p_part int, p_rows bigint, p_files int, p_next jsonb) returns jsonb
language plpgsql as $$
begin
  insert into storage.objects (bucket_id, name, created_at, updated_at) values ('report-files', pg_temp.path(p_id, p_part), now() - interval '2 hours', now() - interval '2 hours') on conflict do nothing;
  return pg_temp.step(p_id, 'part', jsonb_build_object('part', p_part, 'path', pg_temp.path(p_id, p_part), 'bytes', 1000, 'rows', p_rows, 'files', p_files, 'next', p_next));
end;
$$;
-- Every row of one list, with its columns as keys.
create function pg_temp.list(p_id uuid, p_start jsonb, p_table text) returns setof jsonb language sql as $$
  select (select jsonb_object_agg(c.v ->> 'c', r.v -> (c.n - 1)::int) from jsonb_array_elements(s.v -> 'columns') with ordinality c(v, n))
  from jsonb_array_elements(p_start -> 'lists') with ordinality s(v, n)
  join app.report_file_rows f on f.export_id = p_id and f.section_no = (s.v ->> 'no')::int
  cross join lateral jsonb_array_elements(f.rows) with ordinality r(v, n) where s.v ->> 'table' = p_table order by f.chunk_no, r.n $$;

select app.auth_store_password(id, :'pass') from public.staff_profiles where id in (:a_owner, :a_manager, :b_owner);
update public.staff_profiles set email = 'owner.a@test.invalid' where id = :a_owner;

-- ======================================================================== the two lists
select is((select coalesce(string_agg(c.relname::text, ', ' order by c.relname), '') from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not c.relispartition
             and not exists (select 1 from app.company_export_lists l where l.table_name = c.relname)), '',
  'every table is on the list of what goes in the download or of what never does: add a new table to app.company_export_lists');
select is((select coalesce(string_agg(l.table_name, ', '), '') from app.company_export_lists l where to_regclass('public.' || quote_ident(l.table_name)) is null), '',
  'and the lists name no table that is gone');
select is((select coalesce(string_agg(b.id, ', '), '') from storage.buckets b where not exists (select 1 from app.company_export_stores s where s.bucket_id = b.id)), '',
  'the same for every store of files: add a new one to app.company_export_stores');
select is((select coalesce(string_agg(l.table_name, ', '), '') from app.company_export_lists l
           where l.in_download and not exists (select 1 from pg_attribute a where a.attrelid = ('public.' || quote_ident(l.table_name))::regclass
             and a.attname = case l.table_name when 'tenants' then 'id' else 'tenant_id' end and a.attnotnull)), '',
  'a table without a company of its own never goes in');
select is((select array_agg(l.table_name order by l.table_name) from app.company_export_lists l where l.table_name = any (array[
    'product_identity', 'platform_admins', 'platform_activity_log', 'tenant_subscriptions', 'subscription_terms', 'subscription_payments', 'tenant_status_history',
    'tenant_module_overrides', 'sms_price', 'retired_org_ids', 'retired_user_numbers', 'push_subscriptions', 'sms_otps', 'request_keys', 'tracking_links',
    'rating_links', 'wallet_share_links', 'activity_log_chain', 'activity_log_chain_checks']) and l.in_download), null,
  'the Product ID, the console, sign-in secrets and links never do');
select ok((select bool_and(length(why) > 10) from app.company_export_lists where not in_download), 'every table left out says why');
-- A column that sounds like a secret in a table that goes in: left out, or looked at and named here.
select is((select coalesce(string_agg(x, ', ' order by x), '') from (
             select l.table_name || '.' || (c.v ->> 'c') as x from app.company_export_lists l cross join lateral jsonb_array_elements(app.company_export_columns(l.table_name)) c(v)
             where l.in_download) y
           where split_part(x, '.', 2) ~ '(hash|secret|token|passw|otp|_key$|_code$|endpoint)'
             and x not in ('branches.branch_code', 'branches.country_code', 'branches.override_country_code', 'branches.override_state_code', 'branches.pin_code', 'branches.state_code',
               'branch_pincodes.pin_code', 'booking_requests.pin_code', 'booking_requests.otp_id', 'branches.override_phone_country_code', 'customer_addresses.country_code', 'customer_addresses.pin_code', 'customer_addresses.state_code',
               'cash_handovers.is_without_code', 'choice_lists.list_key', 'export_jobs.report_key', 'follow_up_items.dedupe_key', 'leads.pin_code',
               'notification_rules.event_key', 'notification_templates.event_key', 'notifications.event_key', 'offline_changes.outcome_key', 'payment_modes.base_key', 'role_permissions.permission_key', 'roles.base_key', 'sms_credit_entries.currency_code',
               'sms_log.event_key', 'sms_settings.is_mobile_change_otp', 'tenant_settings.address_country_code', 'tenant_settings.address_postal_code', 'tenant_settings.address_state_code',
               'sms_log.failure_code', 'staff_profiles.force_password_reset', 'tenant_settings.country_code', 'tenant_settings.currency_code', 'tenant_settings.is_own_password_change_allowed',
               'tenant_settings.phone_country_code', 'tenant_settings.state_code', 'voucher_uses.voucher_code_id', 'voucher_uses.voucher_code_id:name')), '',
  'no column that may hold a secret is in the download');
select is((select coalesce(string_agg(l.table_name, ', '), '') from app.company_export_lists l
           where l.in_download and app.company_export_columns(l.table_name) @> '[{"c": "tenant_id"}]'), '', 'the inner number of the company is in no list');

-- ======================================================================== who may ask, and how
select is(pg_temp.ask(:a_manager) ->> 'error', 'not_allowed', 'only a Super Admin may ask');
select is(pg_temp.svc('select public.company_download_action(gen_random_uuid(), ''198.51.100.81'', ''ask'', ''{}'')') ->> 'error' like '42501%', true, 'and nobody without a sign-in');
select is(pg_temp.door(:a_owner, 'ask') ->> 'outcome', 'wrong', 'without a password or a code: no download');
select is(pg_temp.ask(:a_owner, 'Wrong-pass-1') ->> 'outcome', 'wrong', 'nor with a wrong password');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_owner), 2, 'which counts like a wrong password at sign-in');
select is((select count(*) from public.export_jobs where kind = 'owner_full_download'), 0::bigint, 'nothing was asked for yet');
select is(pg_temp.door(:a_owner, 'send_code', '{"email_ready": false}') ->> 'outcome', 'no_email', 'without email there is no code');

create temp table c as select pg_temp.door(:a_owner, 'send_code', '{"email_ready": true}') as v;
select is(v ->> 'outcome' || ' ' || (v ->> 'email'), 'sent owner.a@test.invalid', 'a code goes to the person''s own address') from c;
select is(pg_temp.door(:a_owner, 'ask', jsonb_build_object('code', v ->> 'code')) ->> 'outcome', 'expired', 'it works only in the sign-in that asked for it') from c;
select ok(app.request_key_secret_answer('company_download_action:send_code'), 'and is never kept with the one-time key');
savepoint s;
select is(pg_temp.door(:a_owner, 'ask', jsonb_build_object('session', v ->> 'session', 'code', '000000')) ->> 'outcome', 'wrong', 'a wrong code is refused') from c where v ->> 'code' <> '000000';
select is(pg_temp.door(:a_owner, 'ask', jsonb_build_object('session', v ->> 'session', 'code', v ->> 'code')) ->> 'outcome', 'ok', 'the right code asks for the download') from c;
select is(pg_temp.door(:a_owner, 'ask', jsonb_build_object('session', v ->> 'session', 'code', v ->> 'code')) ->> 'outcome', 'expired', 'and works once') from c;
rollback to s;
select is((select array_agg(pg_temp.door(:a_owner, 'ask', jsonb_build_object('session', v ->> 'session', 'code', '1')) ->> 'outcome' order by g) from c, generate_series(1, 3) g), array['wrong', 'wrong', 'too_many_tries'], 'three tries for one code');
rollback to s;
select is((select count(*) from app_auth.sign_in_codes where purpose = 'company_download' and handover_id is null and session_id is not null), 1::bigint, 'the code is not one for signing in');

-- ======================================================================== asking
create temp table a as select pg_temp.ask(:a_owner) as v;
select is(v ->> 'outcome', 'ok', 'with the password it is asked for') from a;
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_owner), 0, 'and the count of wrong ones starts again');
select is(pg_temp.ask(:a_owner) ->> 'outcome', 'already_making', 'one at a time for a company');
select is((select count(*) from public.activity_log where tenant_id = :tenant_a and action = 'company.export.asked' and created_by = :a_owner), 1::bigint, 'it is in the activity log');
select is((select array_agg(distinct recipient_staff_id) from public.notifications where event_key = 'access.company_download_asked'),
          (select array_agg(id order by id) from app.money_owner_ids(:tenant_a) id), 'every Super Admin is told');
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', v ->> 'id', 'part', 1)) ->> 'error', 'not_ready', 'nothing to open yet') from a;
select is(jsonb_array_length(pg_temp.svc('select public.report_files_due(20)') -> 'make'), 0, 'the asker''s own run has it first');
update app.report_file_runs set queued_at = now() - interval '1 minute';
select is(pg_temp.svc('select public.report_files_due(20)') -> 'make', jsonb_build_array(v ->> 'id'), 'and the every-minute run after that') from a;

-- ======================================================================== one moment
insert into storage.objects (bucket_id, name, metadata) values
  ('attachments', 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000001/0a000000-0000-4000-8000-000000000001.jpg', '{"size": 1000}'),
  ('attachments', 'e2000000-0000-4000-8000-000000000000/customers/e2d00000-0000-4000-8000-000000000001/0b000000-0000-4000-8000-000000000001.jpg', '{"size": 1000}')
  on conflict do nothing;
-- A photo that was removed and a document that was taken back, whose files the store has not dropped yet.
insert into storage.objects (bucket_id, name, metadata)
select x.b, x.p, '{"size": 1000}'::jsonb from (
  (select 'attachments' as b, storage_path as p from public.attachments where tenant_id = :tenant_a and id <> 'd1d40000-0000-4000-8000-000000000001' order by id limit 1)
  union all (select 'staff-documents', storage_path from public.staff_documents where tenant_id = :tenant_a order by id limit 1)) x on conflict do nothing;
create temp table gone as
select 'attachments' as t, id, storage_path from (select * from public.attachments where tenant_id = :tenant_a and id <> 'd1d40000-0000-4000-8000-000000000001' order by id limit 1) x
union all select 'staff_documents', id, storage_path from (select * from public.staff_documents where tenant_id = :tenant_a order by id limit 1) x;
alter table public.attachments disable trigger user;
alter table public.staff_documents disable trigger user;
update public.attachments set erased_at = now() where id in (select id from gone where t = 'attachments');
update public.staff_documents set removed_at = now(), removed_by = :a_owner where id in (select id from gone where t = 'staff_documents');
alter table public.attachments enable trigger user;
alter table public.staff_documents enable trigger user;
select is((select count(*) from gone g join storage.objects o on o.name = g.storage_path), 2::bigint, 'the store still holds a removed photo and a removed document');
-- A photo in the recycle bin: removed by the staff, still in the store.
insert into storage.objects (bucket_id, name, metadata) values ('attachments', 'd1000000-0000-4000-8000-000000000000/bin/0a000000-0000-4000-8000-0000000000bb.jpg', '{"size": 1000}');
insert into gone select 'attachments', gen_random_uuid(), 'd1000000-0000-4000-8000-000000000000/bin/0a000000-0000-4000-8000-0000000000bb.jpg';
alter table public.attachments disable trigger user;
insert into public.attachments (id, tenant_id, customer_id, purpose, storage_path, file_name, mime_type, size_bytes, deleted_at, deleted_by, delete_reason)
select g.id, :tenant_a, 'd1d00000-0000-4000-8000-000000000001', 'customer_photo', g.storage_path, 'bin.jpg', 'image/jpeg', 1000, now(), :a_owner, 'Wrong person' from gone g where g.storage_path like '%/bin/%';
alter table public.attachments enable trigger user;
-- What was typed about a customer whose details are removed (recurring orders), beside the same of one who is still there.
create temp table told as select p.id as known, gen_random_uuid() as removed, gen_random_uuid() as customer from public.recurring_plans p where p.tenant_id = :tenant_a order by p.id limit 1;
insert into public.customers (id, tenant_id, name, source) select customer, :tenant_a, 'Soon removed', 'phone' from told;
alter table public.customers disable trigger user;
alter table public.recurring_plans disable trigger user;
insert into public.recurring_plans select (jsonb_populate_record(p, jsonb_build_object('id', t.removed, 'customer_id', t.customer, 'address_id', null, 'plan_type', 'reminder'))).* from told t join public.recurring_plans p on p.id = t.known;
update public.customers set status = 'anonymised', name = 'Removed', anonymised_at = now() where id = (select customer from told);
alter table public.customers enable trigger user;
alter table public.recurring_plans enable trigger user;
insert into public.recurring_plan_calls (tenant_id, branch_id, plan_id, call_purpose, outcome, declined_reason, reason_text, request_key, created_by)
select :tenant_a, p.branch_id, x.id, 'confirm', 'declined', 'other', x.w || ' said on the phone', gen_random_uuid(), :a_owner
from told t cross join lateral (values (t.known, 'known'), (t.removed, 'removed')) x(id, w) join public.recurring_plans p on p.id = x.id;
insert into public.recurring_plan_changes (tenant_id, branch_id, plan_id, change_kind, reason, request_key, created_by)
select :tenant_a, p.branch_id, x.id, 'cancel', x.w || ' typed as the reason', gen_random_uuid(), :a_owner
from told t cross join lateral (values (t.known, 'known'), (t.removed, 'removed')) x(id, w) join public.recurring_plans p on p.id = x.id;
-- The audit trail also tells about HomeDesk's own records, and keeps whole rows as they were.
select app.log_activity(:tenant_a, 'company.record.updated', x.t, null, null, '{"note": "own-record-of-homedesk"}'::jsonb, '{"note": "own-record-of-homedesk"}'::jsonb)
from unnest(array['tenant_subscriptions', 'subscription_terms', 'subscription_payments', 'tenant_module_overrides', 'tenant_status_history', 'sms_price']) x(t);
select app.log_activity(:tenant_a, 'company.record.updated', 'branches', null, null, '{"name": "before-the-change", "set_by_user_id": "0f000000-0000-4000-8000-00000000abcd"}'::jsonb,
  '{"name": "after-the-change", "user_id": "0f000000-0000-4000-8000-00000000abcd", "updated_by_user_id": "0f000000-0000-4000-8000-00000000abcd", "token_hash": "hash-in-the-trail", "whatsapp_api_key_secret_id": "secret-in-the-trail"}'::jsonb);
create temp table s as select pg_temp.start(a.v ->> 'id') as v from a;
select is(s.v ->> 'error', null, 'the copy is made') from s;
select is(s.v ->> 'kind', 'owner_full_download', 'and says what it is') from s;
select is(pg_temp.start(a.v ->> 'id') ->> 'error', 'busy', 'a second run leaves it alone') from a;
create function pg_temp.count_of(p_table text, p_tenant uuid) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute format('select count(*) from public.%I where %I = $1', p_table, case p_table when 'tenants' then 'id' else 'tenant_id' end) into n using p_tenant;
  return n;
end;
$$;
select is((select coalesce(string_agg(l ->> 'table', ', '), '') from s, jsonb_array_elements(s.v -> 'lists') l
           where l ->> 'table' not in ('export_jobs', 'activity_log', 'notifications') and (l ->> 'count')::bigint <> pg_temp.count_of(l ->> 'table', :tenant_a)), '',
  'every list has as many rows as the database');
select is((select array_agg(l ->> 'table' order by l ->> 'table') from s, jsonb_array_elements(s.v -> 'lists') l), (select array_agg(table_name order by table_name) from app.company_export_lists where in_download), 'every list is there, also an empty one');
select ok((select count(*) filter (where (l ->> 'count')::int > 0) > 90 from s, jsonb_array_elements(s.v -> 'lists') l), 'and most hold rows in this test');
select is((select sum((l ->> 'count')::bigint) from s, jsonb_array_elements(s.v -> 'lists') l),
          (select sum(jsonb_array_length(f.rows))::numeric from app.report_file_rows f where f.section_no > 0), 'the pieces hold them all');
select is((select count(*) from app.report_file_rows f cross join lateral jsonb_array_elements(f.rows) r(v) cross join lateral jsonb_array_elements_text(r.v) x(t)
           where x.t in (select id::text from public.jobs where tenant_id = :tenant_b union all select id::text from public.customers where tenant_id = :tenant_b
                         union all select id::text from public.staff_profiles where tenant_id = :tenant_b union all select id::text from public.branches where tenant_id = :tenant_b
                         union all select :tenant_b union all select name from public.customers where tenant_id = :tenant_b)), 0::bigint, 'nothing of another company');
select is((select count(*) from app.report_file_rows f where f.rows::text ~ '\$2[aby]\$' or f.rows::text like '%' || (select product_id from public.product_identity) || '%'), 0::bigint,
          'no password data and no Product ID');
select is((select count(*) from app.report_file_rows f cross join lateral jsonb_array_elements(f.rows) r(v) cross join lateral jsonb_array_elements_text(r.v) x(t)
           where x.t ~ '"[a-z_]*(hash|secret|token|password)[a-z_]*": "(?!\[hidden\])[^"]{16,}'), 0::bigint, 'nor a hash or secret inside the activity log');
-- The audit trail in the download.
create temp table l as select * from pg_temp.list((select (v ->> 'id')::uuid from a), (select v from s), 'activity_log') r;
select is((select count(*) from l where l.r::text like '%own-record-of-homedesk%'), 0::bigint, 'the audit trail leaves out HomeDesk''s own records');
select is((select coalesce(string_agg(distinct l.r ->> 'record_type', ', '), '') from l where l.r ->> 'record_type' in
           (select table_name from app.company_export_lists where not in_download and why like 'HomeDesk''s own%')), '', 'of every kind');
select is((select count(*) from l), (select count(*) from public.activity_log g where g.tenant_id = :tenant_a and g.created_at <= now()
           and coalesce(g.record_type, '') not in (select table_name from app.company_export_lists where why like 'HomeDesk''s own%')), 'and nothing else');
select is((select count(*) from l where l.r ->> 'new_values' like '%after-the-change%' and l.r ->> 'old_values' like '%before-the-change%'), 1::bigint, 'what was changed stands in it');
select is((select count(*) from l where l.r::text like '%0f000000-0000-4000-8000-00000000abcd%' or l.r::text like '%in-the-trail%'), 0::bigint, 'without the inner numbers and hashes');
select is((select count(*) from app.report_file_rows f where f.section_no > 0
           and f.rows::text ~ '\\"([a-z_]*user_id|[a-z_]*_hash|[a-z_]*secret_id|tenant_id|request_key|storage_path)\\": '), 0::bigint, 'nor in any other list');

-- Readable: names beside the numbers, the company's own time, words for yes and no.
create temp table j as select * from pg_temp.list((select (v ->> 'id')::uuid from a), (select v from s), 'jobs') r;
select is((select count(*) from j), pg_temp.count_of('jobs', :tenant_a), 'orders read back');
select is((select count(*) from j join public.jobs o on o.id = (j.r ->> 'id')::uuid left join public.branches b on b.id = o.branch_id left join public.customers c on c.id = o.customer_id
           left join public.workspace_stages st on st.id = o.stage_id
           where (j.r ->> 'branch_id:name', j.r ->> 'customer_id:name', j.r ->> 'stage_id:name', j.r ->> 'created_at')
             is distinct from (b.name, c.name, st.name, to_char(o.created_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI:SS'))), 0::bigint,
          'each order names its location, customer and stage, with the time in India');
select is((select c ->> 't' from s, jsonb_array_elements(s.v -> 'lists') l, jsonb_array_elements(l -> 'columns') c where l ->> 'table' = 'jobs' and c ->> 'c' = 'is_pending_lead'), 'bool', 'the server knows which columns are yes or no');

-- Photos.
select is((select s.v -> 'files' ->> 'count' from s), (select count(*)::text from storage.objects o where o.bucket_id in ('attachments', 'staff-documents')
           and exists (select 1 from public.attachments t where t.tenant_id = :tenant_a and t.storage_path = o.name and t.erased_at is null and t.deleted_at is null
                       union all select 1 from public.staff_documents d where d.tenant_id = :tenant_a and d.storage_path = o.name and d.removed_at is null)),
          'as many photos and documents as the store holds for this company');
create temp table f as select r.v as v from a, app.report_file_rows x cross join lateral jsonb_array_elements(x.rows) r(v) where x.export_id = (a.v ->> 'id')::uuid and x.section_no = -1;
select is((select count(*) from f join gone g on g.storage_path = f.v ->> 1), 0::bigint, 'without the removed ones, also while the store still has them');
select is((select count(*) from a, s, gone g cross join lateral pg_temp.list((a.v ->> 'id')::uuid, s.v, g.t) r where r ->> 'id' = g.id::text and r ->> 'storage_path' is null), 3::bigint,
          'and their lists name no file for them');
select is((select count(*) from f where v ->> 1 not like 'd1000000-0000-4000-8000-000000000000/%'), 0::bigint, 'and none of another');
select ok((select bool_and(v ->> 2 ~ '^(Photos|Staff documents)/[^/]+/([^/]+/)?[^/]+\.[a-z0-9]{2,5}$') and count(distinct v ->> 2) = count(*) from f), 'each with a name of its own that says whose it is');
select is((select r ->> 'storage_path' from a, s, pg_temp.list((a.v ->> 'id')::uuid, s.v, 'attachments') r where r ->> 'id' = 'd1d40000-0000-4000-8000-000000000001'),
          (select v ->> 2 from f where v ->> 1 like '%/0a000000-0000-4000-8000-000000000001.jpg'), 'and the list of photos says where to find it');
select is((select (s.v -> 'missing' ->> 'count')::bigint from s),
          (select count(*) from (select storage_path from public.attachments where tenant_id = :tenant_a and erased_at is null and deleted_at is null union all select storage_path from public.staff_documents where tenant_id = :tenant_a and removed_at is null) x
           where not exists (select 1 from storage.objects o where o.bucket_id in ('attachments', 'staff-documents') and o.name = x.storage_path)),
          'a photo the store lost is counted, not hidden');
select is((select (s.v -> 'staff_photos' ->> 'count')::bigint from s), pg_temp.count_of('staff_photos', :tenant_a), 'and the staff photos');

-- What was typed about a removed customer.
select is((select string_agg(r ->> 'reason_text', ', ') from a, s, pg_temp.list((a.v ->> 'id')::uuid, s.v, 'recurring_plan_calls') r where r ->> 'reason_text' like '%said on the phone'), 'known said on the phone',
          'what was said about a recurring order goes in, but not of a customer whose details are removed');
select is((select string_agg(r ->> 'reason', ', ') from a, s, pg_temp.list((a.v ->> 'id')::uuid, s.v, 'recurring_plan_changes') r where r ->> 'reason' like '%typed as the reason'), 'known typed as the reason',
          'the same for the reasons of its changes');

-- ======================================================================== zips, one after the other
create temp table n as select sum((l ->> 'count')::bigint)::bigint as rows, (max(s.v -> 'files' ->> 'count'))::int + (max(s.v -> 'staff_photos' ->> 'count'))::int as files from s, jsonb_array_elements(s.v -> 'lists') l;
select is(pg_temp.step(a.v ->> 'id', 'part', jsonb_build_object('part', 1, 'path', pg_temp.path(a.v ->> 'id', 1), 'bytes', 10, 'rows', 1, 'files', 0, 'next', '{"list": 1, "chunk": 1}'::jsonb)) ->> 'error',
          'not_stored', 'a zip that is not in the store does not count') from a;
select is(pg_temp.step(a.v ->> 'id', 'part', jsonb_build_object('part', 1, 'path', 'e2000000-0000-4000-8000-000000000000/x.zip', 'bytes', 10, 'rows', 1, 'files', 0)) ->> 'error',
          'value_invalid', 'nor one anywhere else') from a;
select is(pg_temp.part(a.v ->> 'id', 1, n.rows, 0, '{"file": 0}') ->> 'outcome', 'more', 'the first zip is there, and there is more') from a, n;
select is(pg_temp.status(a.v ->> 'id'), 'preparing', 'it is not ready before the last one') from a;
select is(pg_temp.step(a.v ->> 'id', 'pause') ->> 'outcome', 'ok', 'the run may stop here') from a;
select is(pg_temp.svc('select public.report_files_due(20)') -> 'make', jsonb_build_array(v ->> 'id'), 'the next minute takes it up') from a;
select is((pg_temp.svc('select public.report_files_due(20)') -> 'sweep') ? pg_temp.path(v ->> 'id', 1), false, 'the clean-up leaves the finished zips alone') from a;
update public.tenant_settings set branch_label_plural = 'Changed words' where tenant_id = :tenant_a;
update public.customers set name = 'Changed meanwhile' where id = 'd1d00000-0000-4000-8000-000000000001';
create temp table s2 as select pg_temp.start(a.v ->> 'id') as v from a;
select is(s2.v -> 'position', '{"file": 0}', 'from where it stopped') from s2;
select is(s2.v -> 'part', '2', 'with the next number') from s2;
select is(s2.v -> 'lists', s.v -> 'lists', 'on the same copy') from s, s2;
select is(s2.v -> 'words', s.v -> 'words', 'with the same words, so that every file keeps its name') from s, s2;
select is((select count(*) from app.report_file_rows where rows::text like '%Changed meanwhile%'), 0::bigint, 'which does not change with the database');
savepoint s;
select is(pg_temp.part(a.v ->> 'id', 2, 0, n.files + 1, null) ->> 'error', 'rows_missing', 'a wrong count of photos is never ready') from a, n;
rollback to s;
select is(pg_temp.step(a.v ->> 'id', 'smaller') ->> 'outcome', 'ok', 'a store that takes only smaller files gets smaller zips') from a;
select ok((select part_bytes < 50000000 from app.report_file_runs), 'of less than 50 MB');
select is(pg_temp.part(a.v ->> 'id', 2, 0, n.files, null) ->> 'outcome', 'ready', 'with every row and photo it is ready') from a, n;
select is(pg_temp.status(a.v ->> 'id'), 'ready', 'the record says so') from a;
select is((select count(*) from app.report_file_rows), 0::bigint, 'the working copy is gone');
select is((select count(*) from public.notifications where event_key = 'access.company_download_ready' and recipient_staff_id = :a_owner), 1::bigint, 'the asker is told');

-- ======================================================================== the link
create temp table m as select pg_temp.mine(:a_owner) as v;
select is((select jsonb_array_length(v -> 'downloads' -> 0 -> 'parts') from m), 2, 'the page shows how many zips there are');
select is((select (v -> 'downloads' -> 0 ->> 'rows')::bigint from m), (select rows from n), 'and how many rows');
select is(pg_temp.mine(:a_manager) ->> 'error', '42501', 'only for a Super Admin');
select is(jsonb_array_length(pg_temp.mine(:b_owner) -> 'downloads'), 0, 'another company sees nothing of it');
create temp table o as select pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 2)) as v from a;
select is(o.v ->> 'path', pg_temp.path(a.v ->> 'id', 2), 'the asker opens a zip') from o, a;
select is((o.v ->> 'parts')::int, 2, 'and learns which of how many') from o;
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 1)) ->> 'path', pg_temp.path(a.v ->> 'id', 1), 'then the other') from a;
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 3)) ->> 'error', 'not_found', 'there is no third') from a;
select is((select array_agg((new_values ->> 'part')::int order by (new_values ->> 'part')::int) from public.activity_log where tenant_id = :tenant_a and action = 'company.export.downloaded' and created_by = :a_owner),
          array[1, 2], 'every download is in the activity log');
select is((select count(*) from public.notifications where event_key = 'access.company_download_opened'), (select count(*) from app.money_owner_ids(:tenant_a)), 'every Super Admin is told once, not for each zip');
-- Another Super Admin of the same company.
savepoint s;
update public.staff_profiles set role_id = (select role_id from public.staff_profiles where id = :a_owner) where id = :a_manager;
select is(pg_temp.door(:a_manager, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 1)) ->> 'error', 'not_found', 'another Super Admin cannot open it') from a;
select is(jsonb_array_length(pg_temp.mine(:a_manager) -> 'downloads'), 0, 'nor see it on the page');
rollback to s;
savepoint s;
alter table public.staff_profiles disable trigger user;
update public.staff_profiles set role_id = (select role_id from public.staff_profiles where id = :a_manager) where id = :a_owner;
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 1)) ->> 'error', 'not_allowed', 'nor the asker who is no longer one') from a;
rollback to s;
select is(jsonb_array_length((select pg_temp.svc('select public.report_files_due(20)') -> 'remove')), 0, 'it stays for its 24 hours');
select ok((select expires_at <= ready_at + interval '24 hours' from public.export_jobs where id = (v ->> 'id')::uuid), 'and no longer') from a;
savepoint s;
update public.customers set status = 'anonymised', anonymised_at = now(), mobile = null, alternate_phone = null, date_of_birth = null where id = (select id from public.customers where tenant_id = :tenant_a and status = 'active' order by id desc limit 1);
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 1)) ->> 'error', 'link_ended', 'a customer removed since then ends it at once') from a;
rollback to s;
alter table public.export_jobs disable trigger user;
update public.export_jobs set ready_at = now() - interval '25 hours', expires_at = now() - interval '1 hour' where id = (select (v ->> 'id')::uuid from a);
alter table public.export_jobs enable trigger user;
select is(pg_temp.door(:a_owner, 'open', jsonb_build_object('id', a.v ->> 'id', 'part', 1)) ->> 'error', 'link_ended', 'after that it cannot be opened') from a;
select is(pg_temp.svc('select public.report_files_due(20)') -> 'remove', jsonb_build_array(jsonb_build_object('id', a.v ->> 'id', 'paths', jsonb_build_array(pg_temp.path(a.v ->> 'id', 1), pg_temp.path(a.v ->> 'id', 2)))),
          'and all its zips are taken out') from a;
select is(pg_temp.svc(format('select public.report_file_removed(%L)', a.v ->> 'id')) ->> 'error', 'still_stored', 'it is over only when the last one is gone') from a;

-- ======================================================================== a failure is seen
create temp table b as select pg_temp.ask(:a_owner) as v;
select is(pg_temp.start(b.v ->> 'id') ->> 'error', null, 'a second download') from b;
select is(pg_temp.part(b.v ->> 'id', 1, 5, 0, '{"list": 2, "chunk": 0}') ->> 'outcome', 'more', 'has its first zip') from b;
select is(pg_temp.svc(format('select public.report_file_fail(%L, ''photo_missing'')', b.v ->> 'id')) ->> 'status', 'failed', 'one photo that cannot be read fails it') from b;
select is((select d ->> 'error' from b, jsonb_array_elements(pg_temp.mine(:a_owner) -> 'downloads') d where d ->> 'id' = b.v ->> 'id'), 'photo_missing', 'the page says so');
select is((select count(*) from public.notifications where event_key = 'access.company_download_failed' and recipient_staff_id = :a_owner), 1::bigint, 'and the asker is told');
select ok((pg_temp.svc('select public.report_files_due(20)') -> 'sweep') ? pg_temp.path(b.v ->> 'id', 1), 'its zips are swept') from b;

-- ======================================================================== five in a day
savepoint s;
insert into public.export_jobs (tenant_id, kind, file_format, request_key, created_by, status, error)
select :tenant_a, 'owner_full_download', 'zip', gen_random_uuid(), :a_owner, 'failed', 'failed' from generate_series(1, 6);
select is(pg_temp.ask(:a_owner) ->> 'outcome', 'ok', 'a download that failed does not count for the five of a day');
rollback to s;
insert into public.export_jobs (tenant_id, kind, file_format, request_key, created_by, status)
select :tenant_a, 'owner_full_download', 'zip', gen_random_uuid(), :a_owner, 'expired' from generate_series(1, 5);
select is(pg_temp.ask(:a_owner) ->> 'outcome', 'too_many', 'one that was made does');
rollback to s;
-- A server that falls over while it copies leaves no trace of the try.
create temp table q as select pg_temp.ask(:a_owner) as v;
update app.report_file_runs set queued_at = now() - interval '110 minutes' where export_id = (select (v ->> 'id')::uuid from q);
select is(pg_temp.svc('select public.report_files_due(20)') -> 'make', jsonb_build_array(v ->> 'id'), 'one that waits is tried again') from q;
update app.report_file_runs set queued_at = now() - interval '121 minutes' where export_id = (select (v ->> 'id')::uuid from q);
select is(jsonb_array_length(pg_temp.svc('select public.report_files_due(20)') -> 'make'), 0, 'but not for longer than two hours');
select is(pg_temp.status(v ->> 'id'), 'failed', 'then it has failed, and the next one can be asked for') from q;
rollback to s;

-- ======================================================================== the removal period
select is(jsonb_array_length((select pg_temp.svc('select public.report_files_due(20)') -> 'make')), 0, 'nothing is being made');
update public.tenant_subscriptions set status = 'scheduled_for_removal', removal_scheduled_at = now(), suspended_at = now() - interval '91 days' where tenant_id = :tenant_a;
create temp table r as select pg_temp.ask(:a_owner) as v;
select is(r.v ->> 'outcome', 'ok', 'a Super Admin of a company that is being removed can still ask') from r;
select is(pg_temp.start(r.v ->> 'id') ->> 'error', null, 'and it is made') from r;
select is(pg_temp.part(r.v ->> 'id', 1, n.rows + 0, n.files, null) ->> 'error', 'rows_missing', 'with today''s counts') from r, n;
select is(pg_temp.svc(format('select public.report_file_fail(%L, ''failed'')', r.v ->> 'id')) ->> 'status', 'failed', 'or fails') from r;
-- Its records do not stop the removal.
select lives_ok($$ select app.p4_remove_tenant_data('d1000000-0000-4000-8000-000000000000') $$, 'the records of downloads go with the company');

select * from finish();
rollback;
