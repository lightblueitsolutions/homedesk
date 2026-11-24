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

## Support read twins after out-of-order migrations (DL-1508)

Support reads company data through read-only "twin" rules made by `app.p4_mirror_support_reads()`. A pull request merged after PR 75 whose migrations are numbered before `20261202500000` runs after it on the hosted database, so its new Super admin read rules get no twin. After each such merge, add a migration numbered after the newest one that contains only:

```sql
select app.p4_mirror_support_reads();
```

Check on the hosted database (no rows means every rule has its twin):

```sql
select p.tablename, p.policyname
from pg_policies p
where p.schemaname = 'public' and p.cmd in ('SELECT', 'ALL') and p.permissive = 'PERMISSIVE'
  and p.qual like '%app.is_super_admin()%'
  and p.tablename not in ('platform_admins', 'platform_activity_log', 'sms_templates')
  and not exists (select 1 from pg_policies t
                  where t.schemaname = 'public' and t.tablename = p.tablename
                    and t.policyname = left(p.policyname, 50) || '_support');
```
