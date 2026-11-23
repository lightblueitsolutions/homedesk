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
