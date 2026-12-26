-- Standard 6.1 §13.2, §13.3 A3-A5, C9 (DL-3610..3616, TC-P10M13-02): read and write rules work out
-- each list once per query, and every table has one read rule per action. Who sees what is unchanged:
--   1. each of the 29 rewritten rules gives the same answer as its old text, row by row, for every
--      seeded person (both companies, platform Super admin and Support, signed out), in normal and AI
--      assistant sessions, with the seeded grants and with grants changed many ways;
--   2. no rule calls a helper per row and no bare helper or auth call is left (the standard's CI check);
--   3. one permissive rule per table, action and role; Support's read access folded into each read rule.
begin;
\ir _fixtures.psql

select plan(13);

-- The rules as they were before this change (text as Postgres stored it), and how the Support
-- mirror folded read rules.
-- attachments_select also has the later condition on bill photos (DL-5731), written the slow way.
create temp table old_rules (tablename text, policyname text, cmd text, using_old text, check_old text);
insert into old_rules values
  ($q$branches$q$, $q$branches_update$q$, $q$UPDATE$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR app.manages_branch(id))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR app.manages_branch(id))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$),
  ($q$staff_profiles$q$, $q$staff_profiles_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND app.can_see_staff(id)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$staff_profiles$q$, $q$staff_profiles_update$q$, $q$UPDATE$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND app.can_see_staff(id)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND app.can_see_staff(id)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$),
  ($q$staff_branches$q$, $q$staff_branches_insert$q$, $q$INSERT$q$, $q$$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.has_permission('access.manage_staff'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[])) AND app.can_see_staff(staff_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$),
  ($q$customer_addresses$q$, $q$customer_addresses_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$customer_notes$q$, $q$customer_notes_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$customer_notes$q$, $q$customer_notes_insert$q$, $q$INSERT$q$, $q$$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$customer_notes$q$, $q$customer_notes_update$q$, $q$UPDATE$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$customer_flags$q$, $q$customer_flags_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$customer_flags$q$, $q$customer_flags_insert$q$, $q$INSERT$q$, $q$$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$customer_flags$q$, $q$customer_flags_update$q$, $q$UPDATE$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$attachments$q$, $q$attachments_insert$q$, $q$INSERT$q$, $q$$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$attachments$q$, $q$attachments_update$q$, $q$UPDATE$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$, $q$((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id))$q$),
  ($q$jobs$q$, $q$jobs_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.queue_branch_ids() AS queue_branch_ids)::uuid[])) OR (id IN ( SELECT unnest(app.my_job_ids()) AS unnest)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$invoice_rows$q$, $q$invoice_rows_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$delivery_fees$q$, $q$delivery_fees_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)) OR (bill_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$payments$q$, $q$payments_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)) OR (collected_by_staff_id = ( SELECT app.current_staff_id() AS current_staff_id)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$incentive_job_shares$q$, $q$incentive_job_shares_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((job_id IN ( SELECT j.id
   FROM jobs j
  WHERE ((j.tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((j.branch_id = ANY (( SELECT app.queue_branch_ids() AS queue_branch_ids)::uuid[])) OR (j.branch_id = ANY (( SELECT app.earnings_branch_ids() AS earnings_branch_ids)::uuid[])))))) OR (job_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$saved_reports$q$, $q$saved_reports_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((owner_staff_id = ( SELECT app.current_staff_id() AS current_staff_id)) OR (( SELECT (app.has_permission('insights.view_reports'::text) OR app.has_permission('insights.view_money_reports'::text))) AND (shared_role_ids @> ARRAY[( SELECT app.current_role_id() AS current_role_id)])))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$reconciliation_uploads$q$, $q$reconciliation_uploads_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (branch_id = ANY (( SELECT app.branch_ids_with('insights.reconciliation_upload'::text) AS branch_ids_with)::uuid[])) OR ((branch_id IS NULL) AND ( SELECT (app.has_permission('insights.reconciliation_upload'::text) AND app.has_permission('access.all_branches'::text)))))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$customer_people$q$, $q$customer_people_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$job_payment_choices$q$, $q$job_payment_choices_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((branch_id = ANY (( SELECT app.money_branch_ids() AS money_branch_ids)::uuid[])) OR (job_id IN ( SELECT unnest(app.my_job_ids()) AS unnest)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$staff_photos$q$, $q$staff_photos_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_see_staff(staff_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$location_requests$q$, $q$location_requests_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ((created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR ( SELECT app.is_owner() AS is_owner) OR ((job_id IS NOT NULL) AND app.can_see_job(branch_id, job_id)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$location_changes$q$, $q$location_changes_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (( SELECT app.is_owner() AS is_owner) OR ((job_id IS NOT NULL) AND app.can_see_job(branch_id, job_id)) OR (app.can_see_branch(branch_id) AND ( SELECT app.has_permission('jobs.view_queue'::text) AS has_permission)))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$urgent_surcharges$q$, $q$urgent_surcharges_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_see_job(branch_id, job_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$staff_documents$q$, $q$staff_documents_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.staff_doc_is_desk(staff_id)) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$document_views$q$, $q$document_views_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND (EXISTS ( SELECT 1
   FROM staff_documents d
  WHERE ((d.tenant_id = document_views.tenant_id) AND (d.id = document_views.document_id) AND app.staff_doc_is_desk(d.staff_id))))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$),
  ($q$attachments$q$, $q$attachments_select$q$, $q$SELECT$q$, $q$(((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND app.can_view_customer(customer_id) AND ((purpose <> 'complaint_photo'::text) OR (complaint_id IN ( SELECT c.id
   FROM complaints c))) AND ((purpose <> 'invoice_photo'::text) OR (job_id IN ( SELECT j.id
   FROM jobs j
  WHERE ((j.branch_id = ANY (app.money_branch_ids())) OR (j.id = ANY (app.my_job_ids_for('money'::text)))))))) OR ( SELECT app.is_super_admin() AS is_super_admin))$q$, $q$$q$);
create function pg_temp.fold(p_qual text) returns text language sql as $$
  select format('(%s) or ((select app.is_platform_support()) and (%s))', p_qual,
                replace(p_qual, 'app.is_super_admin()', 'app.is_platform_support()'))
$$;
-- The expected old expression (folded for read rules that are mirrored) and the live one.
create temp view compare as
select o.tablename, o.policyname,
       case when o.cmd = 'SELECT' and o.using_old like '%app.is_super_admin()%' then pg_temp.fold(o.using_old)
            else nullif(o.using_old, '') end as using_old,
       nullif(o.check_old, '') as check_old,
       p.qual as using_new, p.with_check as check_new
from old_rules o
join pg_policies p on p.schemaname = 'public' and p.tablename = o.tablename and p.policyname = o.policyname;

-- Signs in (fresh live session; an AI assistant session when p_ai) and counts rows where the old and
-- new rule disagree, on every rewritten rule, read as the test runner so every row is looked at.
-- A rule lets a row through only when it is true (unknown counts as no), so that is what is compared.
create function pg_temp.disagreements(p_ai boolean) returns table (who uuid, rule text, n bigint)
language plpgsql as $$
declare
  u record; c record; v bigint;
begin
  for u in select sp.user_id as id from public.staff_profiles sp where sp.user_id is not null
           union select pa.user_id from public.platform_admins pa
           union select null::uuid
  loop
    if u.id is null then
      perform set_config('request.jwt.claims', '', true);
    else
      perform pg_temp.login_as(u.id);
      if p_ai then
        update app_auth.sessions set is_ai_connector = true
        where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid and kind = 'staff';
      end if;
    end if;
    for c in select * from compare loop
      if c.using_old is not null then
        execute format('select count(*) from public.%I where coalesce((%s), false) <> coalesce((%s), false)', c.tablename, c.using_old, c.using_new) into v;
        if v > 0 then who := u.id; rule := c.policyname || ' using'; n := v; return next; end if;
      end if;
      if c.check_old is not null then
        execute format('select count(*) from public.%I where coalesce((%s), false) <> coalesce((%s), false)', c.tablename, c.check_old, c.check_new) into v;
        if v > 0 then who := u.id; rule := c.policyname || ' check'; n := v; return next; end if;
      end if;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- 1. Same answers (7).
select is((select count(*)::int from compare), 29, 'all 29 rewritten rules are compared');
select is_empty('select * from pg_temp.disagreements(false)', 'every rewritten rule gives the old answer, row by row, for every person');
select is_empty('select * from pg_temp.disagreements(true)', 'and in an AI assistant''s session');

savepoint grants;
set local session_replication_role = replica;
update public.role_permissions rp
set scope = case (abs(hashtext(rp.id::text)) % 3) when 0 then 'own' when 1 then 'verification_only' else rp.scope end,
    is_granted = (abs(hashtext(rp.permission_key || rp.role_id::text)) % 4) <> 0;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select r.tenant_id, r.id, pk.key, (array['full', 'own', 'verification_only'])[1 + abs(hashtext(pk.key || r.id::text)) % 3], true
from public.roles r cross join public.permission_keys pk
where abs(hashtext(pk.key || r.id::text)) % 5 = 0
   or pk.key in ('customers.view', 'access.all_branches', 'access.manage_staff', 'access.view_staff_documents')
on conflict (role_id, permission_key) do nothing;
set local session_replication_role = origin;
select is_empty('select * from pg_temp.disagreements(false)', 'same answers after grants change many ways');
set local session_replication_role = replica;
update public.role_permissions set scope = 'own' where permission_key = 'customers.view';
update public.branch_managers set is_active = not is_active;
set local session_replication_role = origin;
select is_empty('select * from pg_temp.disagreements(false)', 'same answers with "own customers" and branch managers switched round');
-- Everyone sees every customer, nobody the order queue or all cash: a bill photo then follows the order's money.
set local session_replication_role = replica;
update public.role_permissions set scope = 'full', is_granted = true where permission_key = 'customers.view';
update public.role_permissions set is_granted = false where permission_key in ('jobs.view_queue', 'money.view_all_cash');
set local session_replication_role = origin;
select is_empty('select * from pg_temp.disagreements(false)', 'same answers for people who see customers and not the order queue');
set local session_replication_role = replica;
update public.roles set is_active = false where not (is_built_in and base_key = 'owner');
set local session_replication_role = origin;
select is_empty('select * from pg_temp.disagreements(false)', 'same answers with every non-Owner role switched off');
rollback to savepoint grants;

-- 2. Worked out once per query (4).
select is_empty($$
  select tablename, policyname from pg_policies,
       lateral (select coalesce(qual, '') || ' ' || coalesce(with_check, '') as expr) e
  where schemaname = 'public'
    and regexp_count(e.expr, 'auth\.(uid|jwt)\(\)', 1, 'i') > regexp_count(e.expr, 'select\s+auth\.(uid|jwt)\(\)', 1, 'i') $$,
  'no bare auth.uid() or auth.jwt() in any rule (standard 6.1 §13.2 CI check)');
select is_empty($$
  select tablename, policyname from pg_policies,
       lateral (select coalesce(qual, '') || ' ' || coalesce(with_check, '') as expr) e
  where schemaname = 'public'
    and regexp_count(e.expr, '(app|private|auth)\.[a-z_]+\(', 1, 'i')
      > regexp_count(e.expr, 'select\s+(app|private|auth)\.[a-z_]+\(', 1, 'i') $$,
  'no bare helper call in any rule: each is worked out once per query');
select is_empty($$
  select tablename, policyname from pg_policies
  where schemaname = 'public'
    and (coalesce(qual, '') || coalesce(with_check, '')) ~ 'app\.[a-z_]+\([a-z_."]+[,)]' $$,
  'no rule passes a column of the row to a helper');
select ok(has_function_privilege('authenticated', 'app.my_seeable_staff_ids()', 'execute')
          and not has_function_privilege('anon', 'app.my_seeable_staff_ids()', 'execute')
          and not has_function_privilege('anon', 'app.my_managed_branch_ids()', 'execute')
          and not has_function_privilege('anon', 'app.my_desk_doc_staff_ids()', 'execute'),
  'the list helpers run for signed-in people only');

-- 3. One permissive rule per table, action and role (2).
select is_empty($$
  select tablename, cmd, roles from pg_policies where schemaname = 'public' and permissive = 'PERMISSIVE'
  group by tablename, cmd, roles having count(*) > 1 $$,
  'one permissive rule per table, action and role (performance advisor: no multiple permissive rules)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and qual like '%is_platform_support()%'
           and cmd = 'SELECT'), (select count(*)::int from app.p4_support_folds),
  'every rule that lets Support read is one the mirror folded and can unfold');

select * from finish();
rollback;
