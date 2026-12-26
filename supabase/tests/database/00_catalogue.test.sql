-- Gate G5: catalogue checks on the database structure itself.
--   every table has row level security on; every table outside the allow-list has a required
--   tenant_id that points at tenants; signed-out visitors have no rights; every foreign key has an
--   index; every tenant table has an index starting with tenant_id; append-only tables refuse
--   update, delete and truncate; helper functions are locked down.
begin;
\ir _fixtures.psql

-- Platform tables without a tenant (Playbook 6 G5 allow-list; pincode_centres arrives in P1-M2).
create temp table allow_list (table_name text primary key);
insert into allow_list values ('platform_admins'), ('permission_keys'), ('pincode_centres');
-- Phase 3: the DLT-registered SMS texts are one platform list (DL-902).
insert into allow_list values ('sms_templates');
-- Phase 4: plans, plan modules, the platform SMS price and the platform log (DL-1502).
-- Landing pages: one fixed list of screens, the same for every company (DL-1930).
insert into allow_list values ('landing_pages');
insert into allow_list values ('plans'), ('plan_modules'), ('sms_price_defaults'), ('platform_activity_log');
-- Standard step 4: the country and state lists, the same for every company (DL-2341).
insert into allow_list values ('region_countries'), ('region_states');
-- Product Admin Console (standard 8.1 §24.2): the one Product ID and the numbers never used again (DL-5601).
insert into allow_list values ('product_identity'), ('retired_org_ids'), ('retired_user_numbers');

-- Append-only tables. Money tables are added here by their modules.
create temp table append_only (table_name text primary key);
insert into append_only values ('activity_log'), ('job_stage_history'),
  ('invoice_rows'), ('delivery_fees'), ('payments'), ('cash_handovers'), ('day_closes'), ('cash_limit_overrides');
-- Messaging (T10).
insert into append_only values ('message_log'), ('ratings');
-- Phase 2 schema (P2 step 1). reconciliation_uploads is append-only too, but rows point at it, so
-- Postgres refuses its truncate before the guard answers: 90_p2_schema checks it on its own.
insert into append_only values ('lead_calls'), ('recurring_plan_changes'), ('recurring_plan_calls'), ('next_step_answers'),
  ('wallet_entries'), ('reconciliation_rows');
-- Payment timing (DL-851): a change of how an order is paid adds a row.
insert into append_only values ('job_payment_choices');
-- Urgent surcharge (P3 step 7, DL-1421): a change adds a row.
insert into append_only values ('urgent_surcharges');
-- Phase 2 earnings (P2 step 1 for step 7): the leaver override is given once and never changes.
insert into append_only values ('recurring_incentive_overrides');
-- Phase 3 schema (P3 step 1): points, voucher uses, membership movements, complaint history, read
-- receipts, document views and the SMS credit ledger.
insert into append_only values ('point_entries'), ('voucher_uses'), ('membership_entries'), ('complaint_updates'),
  ('announcement_reads'), ('document_views'), ('sms_credit_entries');
-- Phase 4 (P4 step 1): subscription payments, state history and prices.
insert into append_only values ('subscription_payments'), ('tenant_status_history'), ('sms_price');

-- Offline mode (P3 step 15): one receipt per change a phone sent, kept for good.
insert into append_only values ('offline_changes');
-- Standard 1.3 (step 10): the shared record of used one-time keys (DL-2400).
insert into append_only values ('request_keys');
-- Standard 6.1 section 10.2: the activity log's hash chain and its daily check results (DL-3503).
insert into append_only values ('activity_log_chain'), ('activity_log_chain_checks');

create temp table app_tables as
  select c.oid, c.relname::text as table_name, c.relrowsecurity as rls
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p');

create temp table fks as
  select con.conrelid, con.conname::text, con.conkey, rel.relname::text as table_name
  from pg_constraint con join pg_class rel on rel.oid = con.conrelid
  join pg_namespace n on n.oid = rel.relnamespace
  where n.nspname = 'public' and con.contype = 'f';

select plan(
    (select count(*)::int from app_tables)                                                  -- rls on
  + (select count(*)::int from app_tables where table_name not in (select table_name from allow_list)) * 3
  + (select count(*)::int from fks)                                                         -- fk indexes
  + (select count(*)::int from append_only) * 3
  + 6
);

-- Row level security switched on everywhere.
select ok(rls, format('row level security is on for %s', table_name)) from app_tables order by table_name;

-- tenant_id: present, uuid, required.
select ok(exists (select 1 from information_schema.columns c
                  where c.table_schema = 'public' and c.table_name = t.table_name and c.column_name = 'tenant_id'
                    and c.data_type = 'uuid' and c.is_nullable = 'NO'),
          format('%s has a required tenant_id', t.table_name))
from app_tables t where t.table_name not in (select table_name from allow_list) order by t.table_name;

-- tenant_id points at tenants (tenants itself: tenant_id is its own id).
select ok(t.table_name = 'tenants'
          or exists (select 1 from pg_constraint con
                     where con.conrelid = t.oid and con.contype in ('f', 'p')
                       and (con.contype = 'p' or con.confrelid = 'public.tenants'::regclass)
                       and con.conkey = array[(select attnum from pg_attribute
                                               where attrelid = t.oid and attname = 'tenant_id')]::int2[]
                       and (con.contype = 'f' or exists (select 1 from pg_constraint f2
                                                         where f2.conrelid = t.oid and f2.contype = 'f'
                                                           and f2.confrelid = 'public.tenants'::regclass))),
          format('%s.tenant_id references tenants', t.table_name))
from app_tables t where t.table_name not in (select table_name from allow_list) order by t.table_name;

-- An index that starts with tenant_id (list queries always filter on it).
select ok(exists (select 1 from pg_index i
                  where i.indrelid = t.oid
                    and i.indkey[0] = (select attnum from pg_attribute where attrelid = t.oid and attname = 'tenant_id')),
          format('%s has an index starting with tenant_id', t.table_name))
from app_tables t where t.table_name not in (select table_name from allow_list) order by t.table_name;

-- Every foreign key has an index whose leading columns are the key's columns.
select ok(exists (select 1 from pg_index i
                  where i.indrelid = f.conrelid
                    and (i.indkey::int2[])[0:array_length(f.conkey, 1) - 1] @> f.conkey
                    and (i.indkey::int2[])[0:array_length(f.conkey, 1) - 1] <@ f.conkey),
          format('foreign key %s on %s has an index', f.conname, f.table_name))
from fks f order by f.table_name, f.conname;

-- Append-only tables refuse update, delete and truncate, even for the database owner.
select throws_ok(format('update public.%I set created_at = created_at', table_name), '42501', null,
                 format('%s refuses update', table_name)) from append_only;
select throws_ok(format('delete from public.%I', table_name), '42501', null,
                 format('%s refuses delete', table_name)) from append_only;
-- Truncate: refused by the table's own guard (42501), or by Postgres itself when other tables point
-- at its rows (0A000, e.g. payments since Phase 3 points point at them). Either way the rows stay,
-- and the guard trigger must still be there for the day nothing points at it (DL-911).
create function pg_temp.truncate_refused(p_table text) returns boolean
language plpgsql as $$
begin
  execute format('truncate public.%I', p_table);
  return false;
exception when insufficient_privilege or feature_not_supported then
  return exists (select 1 from pg_trigger tg where tg.tgrelid = ('public.' || p_table)::regclass
                   and (tg.tgtype & 32) = 32 and not tg.tgisinternal);
end;
$$;
select ok(pg_temp.truncate_refused(table_name), format('%s refuses truncate', table_name)) from append_only;

-- Signed-out visitors have no rights on any table, and no policy names them.
select is_empty($$
  select table_name, privilege_type from information_schema.role_table_grants
  where table_schema = 'public' and grantee in ('anon', 'PUBLIC')
$$, 'signed-out visitors have no table rights');
select is_empty($$
  select tablename, policyname from pg_policies
  where schemaname = 'public' and ('anon' = any (roles) or 'public' = any (roles))
$$, 'no policy applies to signed-out visitors or to everyone');

-- No app function can be run by signed-out visitors.
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and (has_function_privilege('anon', p.oid, 'execute'))
$$, 'signed-out visitors cannot run any app function');

-- Security definer functions all pin their search path.
select is_empty($$
  select n.nspname || '.' || p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('app', 'public') and p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
$$, 'every security definer function pins its search path');

-- Server-only functions are not callable by signed-in users.
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app'
    and p.proname in ('notify', 'log_activity', 'create_tenant', 'create_builtin_roles')
    and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'signed-in users cannot call server-only functions directly');

-- Every tenant table keeps tenant_id, created_at and created_by unchangeable (row defaults trigger).
select is_empty($$
  select t.table_name from app_tables t
  where t.table_name not in (select table_name from allow_list)
    and not exists (select 1 from pg_trigger tg join pg_proc p on p.oid = tg.tgfoid
                    where tg.tgrelid = t.oid and p.proname = 'tg_row_defaults')
    and t.table_name not in (select table_name from append_only)
$$, 'every changeable tenant table has the row defaults trigger');

select * from finish();
rollback;
