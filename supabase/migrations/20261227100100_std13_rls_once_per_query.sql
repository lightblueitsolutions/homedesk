-- Standard 6.1 §13.2 and §13.3 A3, A4, A5, B6, C9: read rules are worked out once per query, and each
-- table has one read rule per action (DL-3610..3616). Tier C (tenant separation), card TC-P10M13-02.
--
-- 1. Per-row helpers. 29 rules called a helper with a column of the row (can_view_customer,
--    can_see_job, can_see_branch, can_see_staff, manages_branch, staff_doc_is_desk), so Postgres ran
--    the helper once per row. Each is replaced by the same test against a list worked out once per
--    query: "column = any ((select app.<list>()))". The lists are new helpers below that return the
--    same people and branches the per-row helpers allowed; the old helpers stay (doors still use them).
--    Four bare has_permission(...) calls are wrapped, and "id in (select unnest(app.my_job_ids()))"
--    becomes "id = any ((select app.my_job_ids()))".
-- 2. Duplicate read rules. Every Super admin read rule had a separate Support "twin" rule (DL-1508),
--    so 135 tables had two read rules, both checked for every row. The mirror now folds the Support
--    part into the source rule itself: "(source) or ((select is Support) and (source for Support))".
--    Who can read what is unchanged; only the number of rules changes. Later migrations that change
--    a read rule still end with `select app.p4_mirror_support_reads();`, which unfolds and refolds.
-- Storage file rules (storage.objects) still check each file's path; a path is only known per file,
-- and they are read one file at a time, never as a list (exception recorded in DL-3615).
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

-- ------------------------------------------------------------------ lists worked out once per query
create or replace function app.my_seeable_staff_ids() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tenant uuid := app.current_tenant_id();
  v_user   uuid := app.session_user_id();
  v_me     uuid := app.current_staff_id();
  v_all    boolean := app.has_permission('access.all_branches');
  v_branch uuid[] := app.visible_branch_ids();
begin
  -- Exactly the people app.can_see_staff(id) allows, as one list.
  if v_tenant is null then
    return '{}'::uuid[];
  end if;
  return coalesce((
    select array_agg(s.id)
    from public.staff_profiles s
    where s.tenant_id = v_tenant
      and (   s.user_id = v_user
           or s.created_by = v_me
           or v_all
           or exists (select 1 from public.staff_branches sb
                      where sb.staff_id = s.id and sb.tenant_id = s.tenant_id and sb.is_active
                        and sb.branch_id = any (v_branch)))), '{}'::uuid[]);
end;
$$;
comment on function app.my_seeable_staff_ids() is
  'The staff the signed-in person may see (same rule as app.can_see_staff), worked out once per query for read rules (standard 6.1 §13.2, DL-3610).';

create or replace function app.my_managed_branch_ids() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_user uuid := app.session_user_id();
begin
  -- Exactly the branches app.manages_branch(id) allows: managed ones and their child branches.
  return coalesce((
    select array_agg(distinct b.id)
    from public.staff_profiles sp
    join public.branch_managers bm on bm.staff_id = sp.id and bm.tenant_id = sp.tenant_id and bm.is_active
    join public.branches b on b.tenant_id = sp.tenant_id
                          and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
    where sp.user_id = v_user and sp.status = 'active'), '{}'::uuid[]);
end;
$$;
comment on function app.my_managed_branch_ids() is
  'The branches the signed-in person manages (same rule as app.manages_branch), worked out once per query (standard 6.1 §13.2, DL-3610).';

create or replace function app.my_desk_doc_staff_ids() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_tenant uuid := app.current_tenant_id();
  v_seen   uuid[] := app.my_seeable_staff_ids();
begin
  -- The people whose documents app.staff_doc_is_desk allows to a non-Owner with the right: people
  -- they may see, except anyone on the Owner role.
  return coalesce((
    select array_agg(s.id)
    from public.staff_profiles s
    where s.tenant_id = v_tenant and s.id = any (v_seen)
      and not coalesce(app.auth_is_owner_role(s.role_id), false)), '{}'::uuid[]);
end;
$$;
comment on function app.my_desk_doc_staff_ids() is
  'Staff whose documents a desk user may open (same rule as app.staff_doc_is_desk without the Owner part), once per query (standard 6.1 §13.2, DL-3610).';

revoke execute on function app.my_seeable_staff_ids(), app.my_managed_branch_ids(), app.my_desk_doc_staff_ids()
  from public, anon;
grant execute on function app.my_seeable_staff_ids(), app.my_managed_branch_ids(), app.my_desk_doc_staff_ids()
  to authenticated;

-- ------------------------------------------------------------------ the 29 rules, same meaning (DL-3611)
alter policy branches_update on public.branches
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR (id = ANY (( SELECT app.my_managed_branch_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR (id = ANY (( SELECT app.my_managed_branch_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy staff_profiles_select on public.staff_profiles
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND (id = ANY (( SELECT app.my_seeable_staff_ids())::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy staff_profiles_update on public.staff_profiles
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND (id = ANY (( SELECT app.my_seeable_staff_ids())::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND (id = ANY (( SELECT app.my_seeable_staff_ids())::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy staff_branches_insert on public.staff_branches
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[])) AND (staff_id = ANY (( SELECT app.my_seeable_staff_ids())::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy customer_addresses_select on public.customer_addresses
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy customer_notes_select on public.customer_notes
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy customer_notes_insert on public.customer_notes
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy customer_notes_update on public.customer_notes
  using (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))))
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy customer_flags_select on public.customer_flags
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy customer_flags_insert on public.customer_flags
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy customer_flags_update on public.customer_flags
  using (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))))
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy attachments_insert on public.attachments
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy attachments_update on public.attachments
  using (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))))
  with check (((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))));

alter policy jobs_select on public.jobs
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.queue_branch_ids() AS queue_branch_ids)::uuid[])) OR (id = ANY (( SELECT app.my_job_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy invoice_rows_select on public.invoice_rows
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id = ANY (( SELECT app.my_job_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy delivery_fees_select on public.delivery_fees
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id = ANY (( SELECT app.my_job_ids())::uuid[])) OR (bill_id = ANY (( SELECT app.my_job_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy payments_select on public.payments
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id = ANY (( SELECT app.my_job_ids())::uuid[])) OR (collected_by_staff_id = ( SELECT app.current_staff_id() AS current_staff_id)))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy incentive_job_shares_select on public.incentive_job_shares
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((job_id IN ( SELECT j.id
   FROM jobs j
  WHERE ((j.tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((j.branch_id = ANY (( SELECT app.queue_branch_ids() AS queue_branch_ids)::uuid[])) OR (j.branch_id = ANY (( SELECT app.earnings_branch_ids() AS earnings_branch_ids)::uuid[])))))) OR (job_id = ANY (( SELECT app.my_job_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy saved_reports_select on public.saved_reports
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((owner_staff_id = ( SELECT app.current_staff_id() AS current_staff_id)) OR (( SELECT (( SELECT app.has_permission('insights.view_reports'::text)) OR ( SELECT app.has_permission('insights.view_money_reports'::text)))) AND (shared_role_ids @> ARRAY[( SELECT app.current_role_id() AS current_role_id)])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy reconciliation_uploads_select on public.reconciliation_uploads
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (branch_id = ANY (( SELECT app.branch_ids_with('insights.reconciliation_upload'::text) AS branch_ids_with)::uuid[])) OR ((branch_id IS NULL) AND ( SELECT (( SELECT app.has_permission('insights.reconciliation_upload'::text)) AND ( SELECT app.has_permission('access.all_branches'::text))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy customer_people_select on public.customer_people
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy job_payment_choices_select on public.job_payment_choices
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id = ANY (( SELECT app.my_job_ids())::uuid[])))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy staff_photos_select on public.staff_photos
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (staff_id = ANY (( SELECT app.my_seeable_staff_ids())::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy location_requests_select on public.location_requests
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR ( SELECT app.is_owner() AS is_owner) OR ((job_id IS NOT NULL) AND (branch_id = ANY (( SELECT app.queue_branch_ids())::uuid[]) OR job_id = ANY (( SELECT app.my_job_ids())::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy location_changes_select on public.location_changes
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR ((job_id IS NOT NULL) AND (branch_id = ANY (( SELECT app.queue_branch_ids())::uuid[]) OR job_id = ANY (( SELECT app.my_job_ids())::uuid[]))) OR ((CASE WHEN branch_id IS NULL THEN ( SELECT app.has_permission('access.all_branches'::text)) ELSE branch_id = ANY (( SELECT app.visible_branch_ids())::uuid[]) END) AND ( SELECT app.has_permission('jobs.view_queue'::text) AS has_permission)))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy urgent_surcharges_select on public.urgent_surcharges
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (branch_id = ANY (( SELECT app.queue_branch_ids())::uuid[]) OR job_id = ANY (( SELECT app.my_job_ids())::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy staff_documents_select on public.staff_documents
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.current_tenant_id()) IS NOT NULL AND (( SELECT app.is_owner()) OR (( SELECT app.has_permission('access.view_staff_documents'::text)) AND staff_id = ANY (( SELECT app.my_desk_doc_staff_ids())::uuid[]))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy document_views_select on public.document_views
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (EXISTS ( SELECT 1
   FROM staff_documents d
  WHERE ((d.tenant_id = document_views.tenant_id) AND (d.id = document_views.document_id) AND (( SELECT app.current_tenant_id()) IS NOT NULL AND (( SELECT app.is_owner()) OR (( SELECT app.has_permission('access.view_staff_documents'::text)) AND d.staff_id = ANY (( SELECT app.my_desk_doc_staff_ids())::uuid[])))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

alter policy attachments_select on public.attachments
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.permission_scope('customers.view'::text)) = 'full'::text OR (( SELECT app.permission_scope('customers.view'::text)) = 'own'::text AND customer_id = ANY (( SELECT app.own_customer_ids())::uuid[]))) AND ((purpose <> 'complaint_photo'::text) OR (complaint_id IN ( SELECT c.id
   FROM complaints c)))) OR ( SELECT app.is_super_admin() AS is_super_admin)));

-- Demo sandbox tables had an Owner read rule and a Super admin read rule: one rule each now.
drop policy if exists demo_sandboxes_owner_read on public.demo_sandboxes;
drop policy if exists demo_sandboxes_super_admin_read on public.demo_sandboxes;
create policy demo_sandboxes_read on public.demo_sandboxes for select to authenticated
  using (((tenant_id = (select app.current_tenant_id())) and (select app.is_owner())) or (select app.is_super_admin()));
drop policy if exists demo_refresh_days_owner_read on public.demo_refresh_days;
drop policy if exists demo_refresh_days_super_admin_read on public.demo_refresh_days;
create policy demo_refresh_days_read on public.demo_refresh_days for select to authenticated
  using (((tenant_id = (select app.current_tenant_id())) and (select app.is_owner())) or (select app.is_super_admin()));

-- ------------------------------------------------------------------ one read rule per table (DL-3612)
-- What the mirror folded, so a later run can unfold it first (the source rule as it was, and the
-- folded rule as Postgres stores it).
create table if not exists app.p4_support_folds (
  tablename   text not null,
  policyname  text not null,
  source_qual text not null,
  folded_qual text not null,
  primary key (tablename, policyname)
);
comment on table app.p4_support_folds is
  'Read rules the Support mirror folded "or is Support and (rule)" into, with the rule before folding (DL-3612). Written only by app.p4_mirror_support_reads.';
alter table app.p4_support_folds enable row level security;
revoke all on app.p4_support_folds from public, anon, authenticated;

create or replace function app.p4_mirror_support_reads() returns integer
language plpgsql
set search_path = ''
as $$
declare
  r       record;
  v_qual  text;
  v_fold  text;
  v_name  text;
  v_now   text;
  v_count integer := 0;
begin
  -- 1. Drop every separate twin made by the old mirror (DL-1508).
  for r in
    select c.relname as tablename, pol.polname as policyname
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    join pg_catalog.pg_description d
      on d.objoid = pol.oid and d.classoid = 'pg_catalog.pg_policy'::regclass and d.objsubid = 0
    where n.nspname = 'public' and d.description = 'p4 support twin'
  loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;

  -- 2. Unfold what this mirror folded before. A rule a later migration replaced (its text is no
  --    longer the folded text) is left as that migration wrote it.
  for r in select f.* from app.p4_support_folds f loop
    select p.qual into v_now from pg_policies p
    where p.schemaname = 'public' and p.tablename = r.tablename and p.policyname = r.policyname;
    if v_now is not null and v_now = r.folded_qual then
      execute format('alter policy %I on public.%I using (%s)', r.policyname, r.tablename, r.source_qual);
    end if;
  end loop;
  delete from app.p4_support_folds;

  -- 3. Fold Support into every Super admin read rule: "(rule) or ((select is Support) and (rule
  --    with Support for Super admin))". Read rules only; any rule that also writes gets a separate
  --    read-only twin as before (none today).
  for r in
    select p.tablename, p.policyname, p.qual, p.cmd
    from pg_policies p
    where p.schemaname = 'public'
      and p.cmd in ('SELECT', 'ALL')
      and p.permissive = 'PERMISSIVE'
      and p.qual like '%app.is_super_admin()%'
      and p.tablename not in ('platform_admins', 'platform_activity_log', 'sms_templates')
  loop
    v_qual := replace(r.qual, 'app.is_super_admin()', 'app.is_platform_support()');
    if r.cmd = 'SELECT' then
      v_fold := format('(%s) or ((select app.is_platform_support()) and (%s))', r.qual, v_qual);
      execute format('alter policy %I on public.%I using (%s)', r.policyname, r.tablename, v_fold);
      select p.qual into v_now from pg_policies p
      where p.schemaname = 'public' and p.tablename = r.tablename and p.policyname = r.policyname;
      insert into app.p4_support_folds (tablename, policyname, source_qual, folded_qual)
      values (r.tablename, r.policyname, r.qual, v_now);
    else
      v_name := left(r.policyname, 50) || '_support';
      execute format(
        'create policy %I on public.%I for select to authenticated using ((select app.is_platform_support()) and (%s))',
        v_name, r.tablename, v_qual);
      execute format('comment on policy %I on public.%I is %L', v_name, r.tablename, 'p4 support twin');
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

comment on function app.p4_mirror_support_reads() is
  'Re-syncs Support read access from every Super admin read rule on public tables: unfolds what it folded before, then folds "or (is Support and (rule))" into each read rule (one read rule per table, standard 6.1 §13.3 A5, DL-3612; was separate twins, DL-1508). Run by migrations only.';
revoke execute on function app.p4_mirror_support_reads() from public, anon, authenticated;

select app.p4_mirror_support_reads();
