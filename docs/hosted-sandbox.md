# Hosted sandbox database

The Supabase project HomeDesk (Mumbai) holds only the Demo Healthcare sandbox. Merging to `main` applies migrations to it through the Supabase GitHub integration; seeds are never applied automatically.

## What was seeded, and how

On 23 Nov 2026 the merge thread ran the Demo Healthcare rows of these seed files by hand, in order, each in one transaction:

1. `supabase/seed/01_demo_tenant.sql`: the company, branches, workspaces and staff.
2. `supabase/seed/03_settings_demo_and_test.sql`: Demo rows only.
3. `supabase/seed/04_customers_demo_and_test.sql`: Demo rows and the Kochi pin codes only.
4. `supabase/seed/05_jobs_demo.sql`: all of it (Demo only).

Never seeded on the hosted project: `02_separation_test_tenant.sql` and every "tenant B" block, which are for preview and test databases only.

## The DEMO sign-in

The DEMO sign-in (Owner of Demo Healthcare) was made the way the server's provisioning step makes any sign-in (DL-030): a bcrypt hash of the password in `app_auth.credentials`, a Supabase Auth user with a random password and a hidden address, linked with `auth_provision_staff_login`. The password itself was never written to git, logs or any file kept after the run. Change it before any real company is added (docs/pre-pilot-checklist.md).

## Adding a later module's demo rows

Run only that seed file's Demo Healthcare rows (tenant `d1000000-0000-4000-8000-000000000000`) in one transaction, after the module's migrations show in the migration list. Record it here.

## Support reads after out-of-order migrations (DL-1508, DL-3613)

Support reads company data through an extra condition that `app.p4_mirror_support_reads()` adds to each Super admin read rule. Since DL-3613 it is folded into the rule itself (`... OR ((select app.is_platform_support()) AND ...)`), recorded in `app.p4_support_folds`, so each table keeps one read rule instead of two (§13.2). Rules that cover every action (`ALL`) still get a separate read-only twin named `<rule>_support`. Any migration that adds or changes a Super admin read rule must end with:

```sql
select app.p4_mirror_support_reads();
```

Check on the hosted database (no rows means every rule has its Support part):

```sql
select p.tablename, p.policyname
from pg_policies p
where p.schemaname = 'public' and p.cmd in ('SELECT', 'ALL') and p.permissive = 'PERMISSIVE'
  and p.qual like '%app.is_super_admin()%'
  and p.qual not like '%app.is_platform_support()%'
  and p.tablename not in ('platform_admins', 'platform_activity_log', 'sms_templates')
  and not exists (select 1 from pg_policies t
                  where t.schemaname = 'public' and t.tablename = p.tablename
                    and t.policyname = left(p.policyname, 50) || '_support');
```

## Company state guard and module list after out-of-order migrations (P4-M2, DL-1518, DL-1519)

Phase 4 steps 3 to 9 (migrations `20261202800000` and `20261202800100`) put a write guard (`a0_p4_write_guard`) on every company table that exists when they run, and wrap the public link pages. A pull request that lands after them with migrations numbered **below** `20261202800000` runs after them on the hosted database (out of order), so:

1. If it adds a company table, end it with a follow-up migration numbered after the newest one that contains:

   ```sql
   select app.p4_attach_write_guards();
   select app.p4_mirror_support_reads();
   ```

2. If the new table belongs to a switchable module (Leads, recurring orders, Loyalty, Insights, Appointments), add it to `app.p4_table_module` in that follow-up (redefine the function with the full list).
3. If it adds a scheduled run for a switchable module, the run must skip companies where `app.module_on(tenant_id, '<module>')` is false or `app.tenant_status(tenant_id) <> 'active'`.
4. If it adds a public link page (no sign-in), the page must answer `not_found` when `app.tenant_paused(<link's tenant>)` is true (DL-1521).
5. If it redefines `public.tracking_page`, `public.rating_page`, `public.submit_rating`, `public.wallet_shared` or `app.locate_find`, keep the paused-company check: the first four are thin wrappers around `app.p4_*_inner`; redefining the original names would remove the check.
6. Since P3-M33 (DL-1842, DL-1844): `wallets` and `wallet_entries` are **not** in the Loyalty list (Pay Later is Money); keep them out when redefining `app.p4_table_module` with the full list. Prepaid sales made by a person are guarded by their own trigger `a1_p4_wallet_loyalty_guard`; spending and giving back prepaid money are Money (DL-1741). A step that writes a loyalty row from inside an everyday step (a cancel, an invoice cut, a write-off) must skip it while `app.module_on(tenant_id, 'loyalty')` is false if it adds something new, or wrap it in `app.loyalty_followup_begin()` / `app.loyalty_followup_end(...)` if it settles a record made earlier. `promoter_pay_lines` and `wallet_share_links` get their guard only when the migration that creates them runs `select app.p4_attach_write_guards();`. Do not redefine `app.points_earn_for_job`, `app.points_give_back_over` or `app.points_reverse_batch`: they are thin wrappers around `*_core`.

Check on the hosted database after each such merge. No rows means every company table has the guard:

```sql
select c.relname
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relispartition
  and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped)
  and not (c.relname = any (app.p4_unguarded_tables()))
  and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'a0_p4_write_guard');
```

And this must return four rows, each `true` (the public pages still go through the paused-company wrappers):

```sql
select p.proname, pg_get_functiondef(p.oid) like '%app.p4\_%\_inner(%' as wrapped
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname in ('tracking_page', 'rating_page', 'submit_rating', 'wallet_shared');
```

Also check that `app.locate_find` still contains `app.tenant_paused`:

```sql
select pg_get_functiondef('app.locate_find(text, inet)'::regprocedure) like '%app.tenant_paused%';
```
