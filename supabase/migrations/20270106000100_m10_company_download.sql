-- The full company download (docs/reports.md section 6, DL-6400 to DL-6409).
--
-- A Super Admin asks for everything the company has in HomeDesk, after giving the password again or
-- a code from an email. It is made by the mechanism of the report files (20261231000500): one record in
-- export_jobs, one run, one working copy, the same every-minute run, the same private store, a link of
-- 24 hours for the person who asked. New here: the rows of every list are copied in ONE statement, so
-- they are from one moment, and the file is a row of numbered zips, made one after the other.

-- ---------------------------------------------------------------- what goes in and what never does
-- Every table of the public schema is here. A new table must be added, or a test fails.
create table app.company_export_lists (
  table_name  text primary key,
  in_download boolean not null,
  -- Columns that stay out of a list that goes in.
  left_out    text[] not null default '{}',
  -- HomeDesk's own records: the audit trail in the download leaves them out too.
  is_ours     boolean not null default false,
  why         text check (in_download = (why is null)),
  check (not (is_ours and in_download))
);
create table app.company_export_stores (
  bucket_id   text primary key,
  in_download boolean not null
);
revoke all on app.company_export_lists, app.company_export_stores from public, anon, authenticated, service_role;
alter table app.company_export_lists enable row level security;
alter table app.company_export_stores enable row level security;
comment on table app.company_export_lists is 'Which tables go in the full company download and which never do (DL-6401). Every new table needs a row.';

insert into app.company_export_stores values ('attachments', true), ('staff-documents', true), ('report-files', false);
insert into app.company_export_lists (table_name, in_download, why, is_ours)
select t, false, w, w like 'HomeDesk''s own%' from (values
  ('HomeDesk''s own identity, a secret of the product', '{product_identity}'::text[]),
  ('HomeDesk''s own people and their log', '{platform_admins,platform_activity_log}'),
  ('HomeDesk''s own records about the subscription; the company sees them under Subscription', '{tenant_subscriptions,subscription_terms,subscription_payments,tenant_status_history,tenant_module_overrides,sms_price}'),
  ('the same for every company: lists of the product', '{plans,plan_modules,landing_pages,permission_keys,region_countries,region_states,pincode_centres,sms_price_defaults,sms_templates}'),
  ('numbers that are never used again, of every company', '{retired_org_ids,retired_user_numbers}'),
  ('keys of devices and codes of sign-ins', '{push_subscriptions,sms_otps,request_keys}'),
  ('open links to customers'' own pages', '{tracking_links,rating_links,wallet_share_links}'),
  ('inner seals and counters that say nothing about the company', '{activity_log_chain,activity_log_chain_checks,job_number_counters,file_removals,map_usage}'),
  ('switches of HomeDesk''s demo company', '{demo_sandboxes,demo_refresh_days}')) x(w, ts), unnest(ts) t;
insert into app.company_export_lists (table_name, in_download, left_out)
select t, true, case t
    when 'location_requests' then '{token_hash}'::text[]
    when 'booking_links' then '{link_code_hash}'
    when 'tenant_settings' then '{whatsapp_api_key_secret_id}'
    when 'export_jobs' then '{storage_path}'
    when 'staff_photos' then '{image}'
    -- The inner number of a sign-in; the person stands in the column beside it.
    when 'activity_log' then '{actor_user_id}'
    when 'staff_profiles' then '{user_id}'
    when 'sms_credit_entries' then '{platform_user_id}'
    else '{}' end
from unnest(array[
  'activity_log', 'announcement_reads', 'announcements', 'appointment_settings', 'appointment_slots', 'attachments', 'bill_photo_checks', 'booking_links',
  'booking_requests', 'branch_holidays', 'branch_hours', 'branch_managers', 'branch_pincodes', 'branch_workspaces', 'branches', 'cash_handover_attempts',
  'cash_handovers', 'cash_limit_overrides', 'choice_lists', 'compensation_settings', 'compensations', 'complaint_updates', 'complaints', 'customer_addresses',
  'customer_flags', 'customer_memberships', 'customer_notes', 'customer_people', 'customers', 'day_closes', 'delay_alert_settings', 'delivery_fees',
  'document_views', 'driver_payouts', 'driver_profile_assignments', 'escalation_settings', 'export_jobs', 'external_driver_branches', 'external_drivers', 'flag_types',
  'follow_up_items', 'free_delivery_entitlements', 'incentive_disputes', 'incentive_job_shares', 'incentive_lines', 'incentive_rule_tiers', 'incentive_rules', 'invoice_rows',
  'job_assignments', 'job_cancel_categories', 'job_custom_values', 'job_notes', 'job_payment_choices', 'job_stage_history', 'job_value_changes', 'jobs', 'lead_calls', 'leads', 'location_changes',
  'location_points', 'location_requests', 'loyalty_settings', 'membership_entries', 'membership_packages', 'message_log', 'message_templates', 'next_step_answers',
  'next_step_rules', 'notification_outbox', 'notification_rules', 'notification_templates', 'notifications', 'offline_changes', 'offline_conflicts', 'owner_handovers', 'payment_modes', 'payment_profile_rules', 'payment_profiles', 'payments',
  'photo_checklist_items', 'point_entries', 'promoter_pay_lines', 'promoters', 'quick_entry_button_branches', 'quick_entry_buttons', 'rating_viewers', 'ratings',
  'reconciliation_rows', 'reconciliation_uploads', 'recurring_incentive_overrides', 'recurring_plan_calls', 'recurring_plan_changes', 'recurring_plan_dates', 'recurring_plans', 'recycle_bin',
  'referrals', 'retention_settings', 'role_permissions', 'roles', 'saved_reports', 'scorecard_settings', 'short_payments', 'sms_credit_entries', 'sms_log', 'sms_settings',
  'staff_branches', 'staff_documents', 'staff_module_exclusions', 'staff_photos', 'staff_profiles', 'tenant_settings', 'tenant_setup', 'tenants', 'transport_options',
  'trips', 'urgent_surcharges', 'vehicle_branches', 'vehicles', 'vip_settings', 'voucher_codes', 'voucher_uses', 'vouchers', 'wallet_entries', 'wallets',
  'workspace_custom_fields', 'workspace_stages', 'workspace_team_rule_changes', 'workspace_upload_rules', 'workspaces']) t;

-- ---------------------------------------------------------------- the run
alter table app.report_file_runs
  -- What the first run found: the lists, their columns and counts, the photos.
  add column contents   jsonb,
  -- Where the next zip starts: {"list": 3, "chunk": 12} or {"file": 40}.
  add column next_at    jsonb,
  add column part_bytes bigint not null default 180000000,
  -- The records of files go with the company when it is removed.
  drop constraint report_file_runs_export_id_fkey,
  add constraint report_file_runs_export_id_fkey foreign key (export_id) references public.export_jobs (id) on delete cascade;
create table app.report_file_parts (
  export_id uuid not null references public.export_jobs (id) on delete cascade,
  part_no   integer not null check (part_no between 1 and 9999),
  path      text not null unique,
  bytes     bigint not null check (bytes > 0),
  row_count bigint not null check (row_count >= 0),
  files     integer not null check (files >= 0),
  stored_at timestamptz not null default now(),
  primary key (export_id, part_no)
);
alter table app.report_file_parts enable row level security;
revoke all on app.report_file_parts from public, anon, authenticated, service_role;
update storage.buckets set allowed_mime_types = array_append(allowed_mime_types, 'application/zip')
where id = 'report-files' and not ('application/zip' = any (allowed_mime_types));

-- ---------------------------------------------------------------- the lists as text
-- The name under which a photo or document stands in the zip: whose it is, what it is, a piece of its id.
create function app.company_export_clean(p text) returns text
language sql
immutable
set search_path = ''
as $$ select coalesce(nullif(btrim(left(regexp_replace(p, '[[:cntrl:]\\/:*?"<>|.]+', ' ', 'g'), 80)), ''), 'No name') $$;
create function app.company_export_file_name(p_table text, p_row jsonb) returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case p_table
    when 'attachments' then 'Photos/' || coalesce(
        (select 'Orders/' || app.company_export_clean(j.job_number) from public.jobs j where j.id = (p_row ->> 'job_id')::uuid),
        (select 'Customers/' || app.company_export_clean(c.name) || ' ' || left(c.id::text, 8) from public.customers c where c.id = (p_row ->> 'customer_id')::uuid),
        'Other') || '/' || replace(p_row ->> 'purpose', '_', ' ')
    when 'staff_documents' then 'Staff documents/' || app.company_export_clean((select s.full_name from public.staff_profiles s where s.id = (p_row ->> 'staff_id')::uuid))
        || ' ' || left(p_row ->> 'staff_id', 8) || '/' || app.company_export_clean((select l.label from public.choice_lists l where l.id = (p_row ->> 'document_type_id')::uuid))
    else 'Staff photos/' || app.company_export_clean((select s.full_name from public.staff_profiles s where s.id = (p_row ->> 'staff_id')::uuid)) end
    || ' ' || left(replace(coalesce(p_row ->> 'id', p_row ->> 'staff_id'), '-', ''), 12)
    || case p_row ->> 'mime_type' when 'image/jpeg' then '.jpg' when 'image/png' then '.png' when 'image/webp' then '.webp' when 'image/heic' then '.heic' else '.pdf' end
$$;

-- What one record of a table is called beside its number.
create function app.company_export_naming(p_table text) returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_table in ('branches', 'customers', 'customer_people', 'workspace_stages', 'payment_modes', 'roles', 'vehicles', 'transport_options', 'external_drivers', 'vouchers',
                     'membership_packages', 'promoters', 'payment_profiles', 'job_cancel_categories', 'flag_types', 'message_templates', 'next_step_rules', 'leads') then 'name'
    when p_table = 'staff_profiles' then 'full_name'
    when p_table = 'jobs' then 'job_number'
    when p_table = 'workspaces' then 'display_name'
    when p_table = 'incentive_rules' then 'rule_name'
    when p_table = 'announcements' then 'title'
    when p_table = 'voucher_codes' then 'code'
    when p_table = 'complaints' then 'complaint_number'
    when p_table in ('choice_lists', 'photo_checklist_items', 'workspace_custom_fields', 'quick_entry_buttons') then 'label' end
$$;

-- What the kept copies of whole records (the audit trail, a change made offline) lose: the inner numbers
-- of sign-ins, hashes, and every column that its own list leaves out.
create function app.company_export_inner_keys() returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select array_agg(distinct k order by k) from (
    select unnest(l.left_out) as k from app.company_export_lists l
    union all select unnest(array['tenant_id', 'request_key'])
    union all select a.attname::text from pg_catalog.pg_attribute a join pg_catalog.pg_class c on c.oid = a.attrelid
    where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and a.attnum > 0 and a.attname ~ '(user_id|_hash|_secret_id)$') x
$$;

-- The columns of one list, in the order of the table: "c" the column ("branch_id:name" for the name
-- beside it), "t" its kind, "x" how it is read, "j" the table a name comes from.
create function app.company_export_columns(p_table text) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with a as (
    select a.attname::text as c, a.attnum, a.atttypid::regtype::text as ty,
      (select f.relname::text from pg_catalog.pg_constraint k join pg_catalog.pg_class f on f.oid = k.confrelid
       where k.conrelid = a.attrelid and k.contype = 'f' and f.relnamespace = 'public'::regnamespace and f.relname <> 'tenants'
         and k.conkey[array_length(k.conkey, 1)] = a.attnum order by k.oid limit 1) as ref
    from pg_catalog.pg_attribute a join app.company_export_lists l on l.table_name = p_table and l.in_download
    where a.attrelid = ('public.' || quote_ident(p_table))::regclass and a.attnum > 0 and not a.attisdropped
      and a.attname not in ('tenant_id', 'request_key') and not (a.attname = any (l.left_out)) and a.atttypid <> 'bytea'::regtype)
  select jsonb_agg(v order by attnum, o) from (
    select attnum, 0 as o, jsonb_build_object('c', c, 't',
        case when ty = 'boolean' then 'bool' when ty in ('integer', 'bigint', 'smallint', 'numeric', 'double precision', 'real') then 'number' when ty = 'uuid' then 'id' else 'text' end,
      'x', case when c = 'storage_path' and p_table in ('attachments', 'staff_documents')
             then format('case when t.%I is null and exists (select 1 from storage.objects o where o.bucket_id = %L and o.name = t.storage_path) then app.company_export_file_name(%L, to_jsonb(t)) end',
                         case p_table when 'attachments' then 'erased_at' else 'removed_at' end, case p_table when 'attachments' then 'attachments' else 'staff-documents' end, p_table)
           when ty = 'jsonb' then format('(case when jsonb_typeof(t.%1$I) = ''object'' then t.%1$I - %2$L::text[] else t.%1$I end)::text', c, app.company_export_inner_keys())
           when ty = 'timestamp with time zone' then format('to_char(t.%I at time zone $3, ''YYYY-MM-DD HH24:MI:SS'')', c)
           when ty like '%[]' then format('array_to_string(t.%I, ''; '')', c)
           else format('t.%I::text', c) end) as v from a
    union all
    select attnum, 1, jsonb_build_object('c', c || ':name', 't', 'text', 'x', format('n%s.v', attnum), 'j', ref, 'n', attnum, 'on', c)
    from a where app.company_export_naming(ref) is not null and ty = 'uuid') y
$$;

-- Which rows of one list go in: those of the company, and of its audit trail not what tells about HomeDesk's own records.
create function app.company_export_rows(p_table text) returns text
language sql
stable
security definer
set search_path = ''
as $$
  select format('t.%I = $2', case p_table when 'tenants' then 'id' else 'tenant_id' end)
    || case p_table when 'activity_log' then format(' and coalesce(t.record_type, '''') <> all (%L::text[])',
         (select array_agg(l.table_name order by l.table_name) from app.company_export_lists l where l.is_ours)) else '' end
$$;

-- Copies every list, the photos' names and the staff photos in one statement, and says what it copied.
create function app.company_export_copy(p_id uuid, p_tenant uuid) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_zone   text := (select ts.time_zone from public.tenant_settings ts where ts.tenant_id = p_tenant);
  v_parts  text[] := '{}';
  v_counts text[] := '{}';
  v_lists  jsonb := '[]'::jsonb;
  v_t      record;
  v_cols   jsonb;
  v_no     integer := 0;
  v_order  text;
  v_out    jsonb;
begin
  for v_t in select l.table_name as name from app.company_export_lists l where l.in_download order by l.table_name loop
    v_no := v_no + 1;
    v_cols := app.company_export_columns(v_t.name);
    -- Oldest first; a table without a time by its own key.
    select string_agg('t.' || quote_ident(a.attname), ', ' order by (a.attname = 'created_at') desc, array_position(i.indkey::int2[], a.attnum)) into v_order
    from pg_catalog.pg_index i join pg_catalog.pg_attribute a on a.attrelid = i.indrelid and (a.attnum = any (i.indkey) or a.attname = 'created_at')
    where i.indrelid = ('public.' || quote_ident(v_t.name))::regclass and i.indisprimary and not a.attisdropped;
    v_parts := v_parts || format(
      'd%1$s as (insert into app.report_file_rows (export_id, section_no, chunk_no, rows)
         select $1, %1$s, ((q.n - 1) / $4)::integer, jsonb_agg(to_jsonb(q.v) order by q.n)
         from (select row_number() over (order by %2$s) as n, array[%3$s]::text[] as v from public.%4$I t %5$s where %6$s) q
         group by 3 returning jsonb_array_length(rows) as k)',
      v_no, v_order, (select string_agg(c.v ->> 'x', ', ' order by c.n) from jsonb_array_elements(v_cols) with ordinality c(v, n)), v_t.name,
      (select string_agg(format('left join (select x.id, x.%I::text as v from public.%I x where x.tenant_id = $2) n%s on n%s.id = t.%I',
                                app.company_export_naming(c.v ->> 'j'), c.v ->> 'j', c.v ->> 'n', c.v ->> 'n', c.v ->> 'on'), ' ' order by c.n)
       from jsonb_array_elements(v_cols) with ordinality c(v, n) where c.v ? 'j'),
      app.company_export_rows(v_t.name));
    v_counts := v_counts || format('select %s, coalesce((select sum(k) from d%s), 0)::bigint, (select count(*) from public.%I t where %s)', v_no, v_no, v_t.name, app.company_export_rows(v_t.name));
    v_lists := v_lists || jsonb_build_object('no', v_no, 'table', v_t.name,
      'columns', (select jsonb_agg(c.v - 'x' - 'j' - 'n' - 'on' order by c.n) from jsonb_array_elements(v_cols) with ordinality c(v, n)));
  end loop;
  -- Photos and documents: those the store holds are files (-1), those it lost are told (-3). One that was
  -- removed is neither, also while the store still has it.
  v_parts := v_parts || $q$files as materialized (
      select 'attachments' as b, a.storage_path as p, app.company_export_file_name('attachments', to_jsonb(a)) as f, (o.metadata ->> 'size')::bigint as z, o.id is not null as here
      from public.attachments a left join storage.objects o on o.bucket_id = 'attachments' and o.name = a.storage_path where a.tenant_id = $2 and a.erased_at is null
      union all
      select 'staff-documents', d.storage_path, app.company_export_file_name('staff_documents', to_jsonb(d)), (o.metadata ->> 'size')::bigint, o.id is not null
      from public.staff_documents d left join storage.objects o on o.bucket_id = 'staff-documents' and o.name = d.storage_path where d.tenant_id = $2 and d.removed_at is null),
    f1 as (insert into app.report_file_rows (export_id, section_no, chunk_no, rows)
      select $1, case when q.here then -1 else -3 end, ((q.n - 1) / $4)::integer, jsonb_agg(case when q.here then jsonb_build_array(q.b, q.p, q.f, q.z) else jsonb_build_array(q.f) end order by q.n)
      from (select *, row_number() over (partition by here order by f, p) as n from files) q group by q.here, 3 returning section_no as s, jsonb_array_length(rows) as k),
    f2 as (insert into app.report_file_rows (export_id, section_no, chunk_no, rows)
      select $1, -2, ((q.n - 1) / 20)::integer, jsonb_agg(jsonb_build_array(q.f, q.b) order by q.n)
      from (select row_number() over (order by p.staff_id) as n, app.company_export_file_name('staff_photos', to_jsonb(p) - 'image') as f, encode(p.image, 'base64') as b
            from public.staff_photos p where p.tenant_id = $2) q group by 3 returning jsonb_array_length(rows) as k)$q$::text;
  v_counts := v_counts || $q$select -1, coalesce((select sum(k) from f1 where s = -1), 0)::bigint, (select count(*) from files where here)$q$::text
    || $q$select -3, coalesce((select sum(k) from f1 where s = -3), 0)::bigint, (select count(*) from files where not here)$q$::text
    || $q$select -2, coalesce((select sum(k) from f2), 0)::bigint, (select count(*) from public.staff_photos where tenant_id = $2)$q$::text;
  execute 'with ' || array_to_string(v_parts, ', ') || ' select jsonb_object_agg(n, jsonb_build_array(k, c)) from (' || array_to_string(v_counts, ' union all ') || ') x(n, k, c)'
  into v_out using p_id, p_tenant, v_zone, app.report_chunk_rows();
  if exists (select 1 from jsonb_each(v_out) e where e.value -> 0 <> e.value -> 1) then
    raise exception 'rows_missing' using errcode = 'P0001', hint = 'rows_missing';
  end if;
  return jsonb_build_object(
    'lists', (select jsonb_agg(l.v || jsonb_build_object('count', (v_out -> (l.v ->> 'no') ->> 0)::bigint, 'chunks', ceil((v_out -> (l.v ->> 'no') ->> 0)::numeric / app.report_chunk_rows())::integer) order by l.n)
              from jsonb_array_elements(v_lists) with ordinality l(v, n)),
    'files', jsonb_build_object('count', (v_out -> '-1' ->> 0)::integer), 'staff_photos', jsonb_build_object('count', (v_out -> '-2' ->> 0)::integer),
    'missing', jsonb_build_object('count', (v_out -> '-3' ->> 0)::integer), 'zone', v_zone, 'as_of', to_char(now() at time zone v_zone, 'YYYY-MM-DD HH24:MI:SS'));
end;
$$;

-- ---------------------------------------------------------------- making (the server only)
create function app.company_export_start(p_id uuid) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e   public.export_jobs;
  v_run app.report_file_runs;
begin
  select * into v_run from app.report_file_runs r where r.export_id = p_id for update skip locked;
  select * into v_e from public.export_jobs e where e.id = p_id;
  if v_run.export_id is null or v_e.status not in ('queued', 'preparing') or v_run.claimed_at > now() - interval '6 minutes' then
    return jsonb_build_object('error', 'busy');
  end if;
  -- A large download takes longer than a sign-in may rest: what counts all the way is that the person
  -- is still a Super Admin of this company.
  if not app.p4_is_company_owner((select s.user_id from public.staff_profiles s where s.id = v_e.created_by), v_e.tenant_id) then
    return app.report_file_close(p_id, 'not_allowed');
  end if;
  update app.report_file_runs r set claimed_at = clock_timestamp(), attempts = r.attempts + 1 where r.export_id = p_id returning * into v_run;
  update public.export_jobs e set status = 'preparing' where e.id = p_id and e.status = 'queued';
  if v_run.contents is null then
    begin
      update app.report_file_runs r set
        -- Counted before the rows are read: a customer removed while this is made ends it too.
        removed_seen = (select count(*) from public.customers c where c.tenant_id = v_e.tenant_id and c.status = 'anonymised')
      where r.export_id = p_id;
      delete from app.report_file_rows r where r.export_id = p_id;
      v_run.contents := app.company_export_copy(p_id, v_e.tenant_id) || jsonb_build_object(
        'company', (select coalesce(t.display_name, t.legal_name) from public.tenants t where t.id = v_e.tenant_id),
        'words', (select jsonb_build_object('branch', ts.branch_label_singular, 'branches', ts.branch_label_plural,
          'customer', ts.customer_label_singular, 'customers', ts.customer_label_plural) from public.tenant_settings ts where ts.tenant_id = v_e.tenant_id));
    exception
      when query_canceled then return app.report_file_close(p_id, 'too_large');
      when others then
        raise warning 'company download %: % %', p_id, sqlstate, sqlerrm;
        return app.report_file_close(p_id, 'failed');
    end;
    v_run.next_at := '{"list": 1, "chunk": 0}';
    update app.report_file_runs r set contents = v_run.contents, next_at = v_run.next_at,
      row_total = (select sum((l ->> 'count')::bigint) from jsonb_array_elements(v_run.contents -> 'lists') l) where r.export_id = p_id;
  end if;
  return v_run.contents || jsonb_build_object('kind', v_e.kind, 'id', p_id, 'tenant_id', v_e.tenant_id, 'position', v_run.next_at, 'part_bytes', v_run.part_bytes,
    'part', (select count(*) + 1 from app.report_file_parts p where p.export_id = p_id));
end;
$$;

create function public.company_download_step(p_id uuid, p_step text, p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e     public.export_jobs;
  v_run   app.report_file_runs;
  v_part  integer := (p_args ->> 'part')::integer;
  v_path  text := p_args ->> 'path';
  v_next  jsonb := nullif(p_args -> 'next', 'null'::jsonb);
  v_rows  bigint;
  v_files bigint;
begin
  select * into v_run from app.report_file_runs r where r.export_id = p_id for update;
  select * into v_e from public.export_jobs e where e.id = p_id;
  if v_e.status is distinct from 'preparing' or v_e.kind <> 'owner_full_download' or v_run.contents is null then
    perform app.admin_fail('not_ready', 'This download is not being made.', '22023');
  end if;
  if p_step = 'pause' then
    update app.report_file_runs r set claimed_at = null where r.export_id = p_id;
    return jsonb_build_object('outcome', 'ok');
  elsif p_step = 'smaller' then
    update app.report_file_runs r set part_bytes = 45000000 where r.export_id = p_id;
    return jsonb_build_object('outcome', 'ok');
  elsif p_step is distinct from 'part' then
    perform app.admin_fail('value_invalid', 'Unknown step.', '22023');
  end if;
  if v_part is distinct from (select count(*) + 1 from app.report_file_parts p where p.export_id = p_id)
     or v_path is distinct from v_e.tenant_id::text || '/' || p_id::text || '-' || v_part || '.zip' then
    perform app.admin_fail('value_invalid', 'Not the next zip of this download.', '22023');
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'report-files' and o.name = v_path) then
    perform app.admin_fail('not_stored', 'The zip is not in the store.', '22023');
  end if;
  insert into app.report_file_parts (export_id, part_no, path, bytes, row_count, files)
  values (p_id, v_part, v_path, (p_args ->> 'bytes')::bigint, (p_args ->> 'rows')::bigint, (p_args ->> 'files')::integer);
  if v_next is not null then
    -- A finished zip is progress: the three tries count for each zip.
    update app.report_file_runs r set next_at = v_next, claimed_at = clock_timestamp(), attempts = 0 where r.export_id = p_id;
    return jsonb_build_object('outcome', 'more');
  end if;
  select sum(p.row_count), sum(p.files) into v_rows, v_files from app.report_file_parts p where p.export_id = p_id;
  if v_rows is distinct from v_run.row_total::bigint
     or v_files is distinct from (v_run.contents -> 'files' ->> 'count')::bigint + (v_run.contents -> 'staff_photos' ->> 'count')::bigint then
    perform app.admin_fail('rows_missing', 'The download does not hold everything.', '22023');
  end if;
  delete from app.report_file_rows r where r.export_id = p_id;
  update public.export_jobs e set status = 'ready', storage_path = (select p.path from app.report_file_parts p where p.export_id = p_id and p.part_no = 1),
    row_count = v_rows, ready_at = now(), expires_at = now() + interval '24 hours' where e.id = p_id;
  perform app.notify(v_e.tenant_id, v_e.created_by, 'access.company_download_ready', '{}'::jsonb, 'export_jobs', p_id, '/export');
  return jsonb_build_object('outcome', 'ready');
end;
$$;

create or replace function app.report_file_close(p_id uuid, p_error text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e public.export_jobs;
begin
  delete from app.report_file_rows r where r.export_id = p_id;
  update public.export_jobs e set status = 'failed', error = left(p_error, 300) where e.id = p_id and e.status in ('queued', 'preparing') returning * into v_e;
  if v_e.kind = 'owner_full_download' then
    perform app.notify(v_e.tenant_id, v_e.created_by, 'access.company_download_failed', '{}'::jsonb, 'export_jobs', p_id, '/export');
  end if;
  -- A file that is ready stays as it is, and the caller is told so: an answer can get lost after the
  -- file was finished.
  return jsonb_build_object('error', p_error, 'status', (select e.status from public.export_jobs e where e.id = p_id));
end;
$$;

-- The step that starts a report file starts this one too: the newest text, with one line more.
do $$
declare
  v_def text := pg_get_functiondef('public.report_file_start(uuid)'::regprocedure);
  v_at  text := E'begin\n  select * into v_run from app.report_file_runs r where r.export_id = p_id for update skip locked;';
begin
  if position(v_at in v_def) = 0 then
    raise exception 'report_file_start has a new shape: add the company download by hand.';
  end if;
  execute replace(v_def, v_at, E'begin\n  if (select e.kind from public.export_jobs e where e.id = p_id) = ''owner_full_download'' then\n    return app.company_export_start(p_id);\n  end if;'
                               || substr(v_at, 6));
end;
$$;

-- As in 20261231000500, and: a download that paused goes on, a download has several stored files.
create or replace function public.report_files_due(p_limit integer default 3) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  for v_id in
    select r.export_id from app.report_file_runs r join public.export_jobs e on e.id = r.export_id
    where (e.status in ('queued', 'preparing') and r.attempts >= 3 and r.claimed_at < now() - interval '6 minutes')
       -- A server that falls over while it copies everything leaves no count of the try.
       or (e.status = 'queued' and e.kind = 'owner_full_download' and r.queued_at < now() - interval '2 hours')
  loop
    perform app.report_file_close(v_id, 'failed');
  end loop;
  return jsonb_build_object(
    -- The oldest file of every company first, then each one's next: many files of one company do not
    -- hold up another.
    'make', coalesce((select jsonb_agg(x.export_id order by x.nr, x.queued_at) from (
      select r.export_id, r.queued_at, row_number() over (partition by e.tenant_id order by r.queued_at) as nr
      from app.report_file_runs r join public.export_jobs e on e.id = r.export_id
      where (e.status = 'queued' and r.queued_at < now() - interval '20 seconds')
         or (e.status = 'preparing' and (r.claimed_at is null or r.claimed_at < now() - interval '6 minutes'))
      order by nr, r.queued_at limit least(greatest(p_limit, 1), 20)) x), '[]'::jsonb),
    'remove', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'paths', case when x.kind = 'owner_full_download'
          then (select jsonb_agg(p.path order by p.part_no) from app.report_file_parts p where p.export_id = x.id) else jsonb_build_array(x.storage_path) end)) from (
      select e.id, e.kind, e.storage_path from public.export_jobs e join app.report_file_runs r on r.export_id = e.id
      where e.status = 'ready' and app.report_file_ended(e, r) and e.storage_path like e.tenant_id::text || '/%'
      order by e.expires_at limit 100) x), '[]'::jsonb),
    -- Files in the store that no ready record stands for: the server stopped between storing and
    -- finishing. An hour is longer than any file takes. A zip of a download that is still being made stays.
    'sweep', coalesce((select jsonb_agg(x.name) from (
      select o.name from storage.objects o
      where o.bucket_id = 'report-files' and coalesce(o.updated_at, o.created_at) < now() - interval '1 hour'
        and not exists (select 1 from public.export_jobs e where e.storage_path = o.name and e.status = 'ready')
        and not exists (select 1 from app.report_file_parts p join public.export_jobs e on e.id = p.export_id where p.path = o.name and e.status in ('preparing', 'ready'))
      order by o.created_at limit 100) x), '[]'::jsonb));
end;
$$;

create or replace function public.report_file_removed(p_id uuid) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_e public.export_jobs;
begin
  select e.* into v_e from public.export_jobs e join app.report_file_runs r on r.export_id = e.id where e.id = p_id and app.report_file_ended(e, r);
  if v_e.id is null then
    perform app.admin_fail('not_found', 'No such ended file.', 'P0002');
  end if;
  if exists (select 1 from storage.objects o where o.bucket_id = 'report-files'
             and (o.name = v_e.storage_path or o.name in (select p.path from app.report_file_parts p where p.export_id = p_id))) then
    perform app.admin_fail('still_stored', 'The file is still in the store.', '22023');
  end if;
  update public.export_jobs e set status = 'expired' where e.id = p_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- "My files" stays the page of the reports.
do $$
declare
  v_def text := pg_get_functiondef('public.report_files()'::regprocedure);
  v_at  text := 'where x.tenant_id = app.current_tenant_id() and x.created_by = app.current_staff_id()';
begin
  if position(v_at in v_def) = 0 then
    raise exception 'report_files has a new shape: leave out the company download by hand.';
  end if;
  execute replace(v_def, v_at, v_at || ' and x.kind = ''report''');
end;
$$;

-- ---------------------------------------------------------------- a paused company
-- Nobody of a company that is overdue or being removed may change anything. Asking for its own data
-- is the one thing its Super Admin still can: only that record passes the write guard.
do $$
declare
  v_def text := pg_get_functiondef('app.tg_p4_write_guard()'::regprocedure);
  v_at  text := E'  if app.tenant_status(v_tenant) <> ''active'' then\n';
begin
  if position(v_at in v_def) = 0 then
    raise exception 'tg_p4_write_guard has a new shape: let the company download pass by hand.';
  end if;
  execute replace(v_def, v_at, E'  if tg_table_name = ''export_jobs'' and tg_op <> ''DELETE'' and to_jsonb(new) ->> ''kind'' = ''owner_full_download'' then\n    return new;\n  end if;\n' || v_at);
end;
$$;

-- ---------------------------------------------------------------- the second proof
alter table app_auth.sign_in_codes
  drop constraint sign_in_codes_purpose_check,
  add constraint sign_in_codes_purpose_check check (purpose in ('sign_in', 'handover_from', 'handover_to', 'company_download')),
  drop constraint sign_in_codes_handover,
  add constraint sign_in_codes_handover check ((purpose in ('sign_in', 'company_download')) = (handover_id is null)),
  add constraint sign_in_codes_download_session check (purpose <> 'company_download' or session_id is not null);

-- The password of the sign-in, or the newest code sent to this sign-in: 'ok', or why not.
create function app.company_download_proof(p_session_id uuid, p_ip inet, p_args jsonb) returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := app.session_user_id();
  v_hash text;
begin
  if p_args ->> 'code' is not null then
    return replace(app.auth_check_code((select c.id from app_auth.sign_in_codes c where c.session_id = p_session_id and c.user_id = v_user and c.purpose = 'company_download'
                                and c.used_at is null and c.cancelled_at is null order by c.created_at desc limit 1), p_args ->> 'code', p_ip), 'too_many', 'too_many_tries');
  end if;
  insert into app_auth.sign_in_state (user_id) values (v_user) on conflict (user_id) do nothing;
  perform 1 from app_auth.sign_in_state s where s.user_id = v_user for update;
  select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_user;
  if v_hash is null or extensions.crypt(left(coalesce(p_args ->> 'password', ''), 200), v_hash) is distinct from v_hash then
    perform app.auth_record_address_failure(p_ip);
    return case when app.auth_count_failure(v_user) then 'locked' else 'wrong' end;
  end if;
  update app_auth.sign_in_state s set failed_password_count = 0, updated_at = now() where s.user_id = v_user;
  return 'ok';
end;
$$;

-- ---------------------------------------------------------------- the page's server step
create function public.company_download_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_me     public.staff_profiles;
  v_out    text;
  v_e      public.export_jobs;
  v_run    app.report_file_runs;
  v_part   app.report_file_parts;
  v_code   text;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_tenant := app.current_tenant_id();
  if v_tenant is null or not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only a Super Admin may do this.', '42501');
  end if;
  select * into v_me from public.staff_profiles s where s.id = app.current_staff_id();

  case p_action
  when 'send_code' then
    if v_me.email is null or not coalesce((p_args ->> 'email_ready')::boolean, false) then
      return jsonb_build_object('outcome', 'no_email');
    end if;
    perform pg_advisory_xact_lock(hashtextextended('company_download_code:' || v_me.id::text, 0));
    if exists (select 1 from app_auth.sign_in_codes c where c.session_id = p_session_id and c.purpose = 'company_download' and c.used_at is null and c.created_at > now() - interval '30 seconds') then
      return jsonb_build_object('outcome', 'wait');
    end if;
    if not app.auth_code_quota_ok('company_download', v_me.user_id) then
      return jsonb_build_object('outcome', 'too_many_codes');
    end if;
    update app_auth.sign_in_codes c set cancelled_at = now() where c.session_id = p_session_id and c.purpose = 'company_download' and c.used_at is null and c.cancelled_at is null;
    v_code := app.auth_new_code();
    insert into app_auth.sign_in_codes (user_id, session_id, code_hash, expires_at, ip_address, purpose)
    values (v_me.user_id, p_session_id, extensions.crypt(v_code, extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip, 'company_download');
    return jsonb_build_object('outcome', 'sent', 'code', v_code, 'email', v_me.email);

  when 'ask' then
    v_out := app.company_download_proof(p_session_id, p_ip, coalesce(p_args, '{}'::jsonb));
    if v_out <> 'ok' then
      return jsonb_build_object('outcome', v_out);
    end if;
    -- One at a time for a company, and five in a day: each is a copy of everything. One that failed gave nothing out.
    perform pg_advisory_xact_lock(hashtextextended('company_download:' || v_tenant::text, 0));
    if exists (select 1 from public.export_jobs e where e.tenant_id = v_tenant and e.kind = 'owner_full_download' and e.status in ('queued', 'preparing')) then
      return jsonb_build_object('outcome', 'already_making');
    elsif (select count(*) from public.export_jobs e where e.tenant_id = v_tenant and e.kind = 'owner_full_download' and e.status <> 'failed' and e.created_at > now() - interval '24 hours') >= 5 then
      return jsonb_build_object('outcome', 'too_many');
    end if;
    insert into public.export_jobs (tenant_id, kind, file_format, request_key, created_by) values (v_tenant, 'owner_full_download', 'zip', gen_random_uuid(), v_me.id) returning * into v_e;
    insert into app.report_file_runs (export_id, session_id) values (v_e.id, p_session_id);
    perform app.log_activity(v_tenant, 'company.export.asked', 'export_jobs', v_e.id, null, null, jsonb_build_object('status', app.tenant_status(v_tenant)));
    perform app.notify(v_tenant, o, 'access.company_download_asked', jsonb_build_object('staff_name', v_me.full_name), 'export_jobs', v_e.id, '/export') from app.money_owner_ids(v_tenant) o;
    return jsonb_build_object('outcome', 'ok', 'id', v_e.id);

  when 'open' then
    if coalesce(p_args ->> 'id', '') !~ '^[0-9a-f-]{36}$' or coalesce(p_args ->> 'part', '') !~ '^[0-9]{1,4}$' then
      perform app.admin_fail('value_invalid', 'Not a download.', '22023');
    end if;
    select * into v_e from public.export_jobs e
    where e.id = (p_args ->> 'id')::uuid and e.tenant_id = v_tenant and e.created_by = v_me.id and e.kind = 'owner_full_download' for update;
    select * into v_run from app.report_file_runs r where r.export_id = v_e.id;
    if v_e.id is null or v_run.export_id is null then
      perform app.admin_fail('not_found', 'This download is not yours.', 'P0002');
    elsif v_e.status = 'expired' or app.report_file_ended(v_e, v_run) then
      perform app.admin_fail('link_ended', 'This link has ended. Ask for the download again.', '22023');
    elsif v_e.status <> 'ready' then
      perform app.admin_fail('not_ready', 'This download is not ready.', '22023');
    end if;
    select * into v_part from app.report_file_parts p where p.export_id = v_e.id and p.part_no = (p_args ->> 'part')::integer;
    if v_part.export_id is null then
      perform app.admin_fail('not_found', 'There is no such zip.', 'P0002');
    end if;
    -- Every zip is written down. The Super Admins are told once for one download, not for each of its zips.
    if v_e.downloaded_at is null then
      update public.export_jobs e set downloaded_at = now() where e.id = v_e.id;
      perform app.notify(v_tenant, o, 'access.company_download_opened', jsonb_build_object('staff_name', v_me.full_name), 'export_jobs', v_e.id, '/export') from app.money_owner_ids(v_tenant) o;
    end if;
    perform app.log_activity(v_tenant, 'company.export.downloaded', 'export_jobs', v_e.id, null, null,
      jsonb_build_object('status', app.tenant_status(v_tenant), 'part', v_part.part_no, 'parts', (select count(*) from app.report_file_parts p where p.export_id = v_e.id)));
    return jsonb_build_object('path', v_part.path, 'part', v_part.part_no, 'parts', (select count(*) from app.report_file_parts p where p.export_id = v_e.id),
      'day', left(v_run.contents ->> 'as_of', 10));
  else
    perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return null;
end;
$$;

-- The page: the Super Admin's own downloads of the last seven days, and whether a code can be sent.
create function public.company_downloads() returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not app.is_owner() or app.current_tenant_id() is null then
    raise exception 'Only a Super Admin may do this.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'has_email', (select s.email is not null from public.staff_profiles s where s.id = app.current_staff_id()),
    'has_password', exists (select 1 from app_auth.credentials c where c.user_id = app.session_user_id() and c.password_hash is not null),
    'downloads', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'asked_at', e.created_at, 'error', e.error, 'rows', e.row_count, 'expires_at', e.expires_at,
        'status', case when app.report_file_ended(e, r) then 'expired' else e.status end,
        'files', (r.contents -> 'files' ->> 'count')::integer + (r.contents -> 'staff_photos' ->> 'count')::integer, 'missing', (r.contents -> 'missing' ->> 'count')::integer,
        'files_done', (select sum(p.files) from app.report_file_parts p where p.export_id = e.id),
        'parts', coalesce((select jsonb_agg(jsonb_build_object('no', p.part_no, 'bytes', p.bytes) order by p.part_no) from app.report_file_parts p where p.export_id = e.id), '[]'::jsonb))
        order by e.created_at desc)
      from public.export_jobs e join app.report_file_runs r on r.export_id = e.id
      where e.tenant_id = app.current_tenant_id() and e.created_by = app.current_staff_id() and e.kind = 'owner_full_download' and e.created_at > now() - interval '7 days'), '[]'::jsonb));
end;
$$;

revoke all on function app.company_export_clean(text), app.company_export_file_name(text, jsonb), app.company_export_naming(text), app.company_export_columns(text), app.company_export_inner_keys(), app.company_export_rows(text),
  app.company_export_copy(uuid, uuid), app.company_export_start(uuid), app.company_download_proof(uuid, inet, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.company_download_step(uuid, text, jsonb), public.company_download_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.company_download_step(uuid, text, jsonb), public.company_download_action(uuid, inet, text, jsonb) to service_role;
revoke all on function public.company_downloads() from public, anon;
grant execute on function public.company_downloads() to authenticated;

-- The one-long-stream download it replaces.
drop function public.company_export_tables(), public.company_export_page(text, integer, integer), public.company_export_files(), public.company_export_started();
drop function app.p4_export_tables(), app.p4_export_owner_tenant();

-- The door for saves with a one-time key learns the new step, and never keeps the emailed code.
do $$
declare
  v_def text := pg_get_functiondef('public.keyed_action(text, uuid, inet, text, jsonb, text)'::regprocedure);
  v_sec text := pg_get_functiondef('app.request_key_secret_answer(text)'::regprocedure);
begin
  if position('''complaints_action'',' in v_def) = 0 or position('''access_action:link'',' in v_sec) = 0 then
    raise exception 'keyed_action or request_key_secret_answer has a new shape: add company_download_action by hand.';
  end if;
  execute replace(v_def, '''complaints_action'',', '''company_download_action'', ''complaints_action'',');
  execute replace(v_sec, '''access_action:link'',', E'''access_action:link'',\n    ''company_download_action:send_code'',');
end;
$$;

-- The four alerts about a download stand in the list of staff alerts (standard 6.1 section 11.3), so a company can
-- switch their push and email like any other. The bell always tells. The list keeps everything else that was added to it.
do $$
declare
  v_def  text := pg_get_functiondef('app.notification_catalogue()'::regprocedure);
  v_next constant text := $x$    ('jobs.new_job', $x$;
begin
  if length(v_def) - length(replace(v_def, v_next, '')) <> length(v_next) then
    raise exception 'company download: the list of staff alerts does not have the new order alert exactly once';
  end if;
  execute replace(v_def, v_next, $x$    ('access.company_download_asked', false, array['staff_name']),
    ('access.company_download_opened', false, array['staff_name']),
    ('access.company_download_ready', false, array[]::text[]),
    ('access.company_download_failed', false, array[]::text[]),
$x$ || v_next);
end;
$$;
