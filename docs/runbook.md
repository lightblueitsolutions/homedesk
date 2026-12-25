# Runbook

Standard 6.1 §19.3 (DL-3651). What to do when something goes wrong. Plain steps a person with the right account can follow. Incidents are recorded in docs/incidents.md; that file also has the runbook for database logs that could hold passwords.

## Who holds each account

| Account                                    | Used for                                           | Held by         |
| ------------------------------------------ | -------------------------------------------------- | --------------- |
| GitHub organisation `lightblueitsolutions` | Code, pull requests, CI                            | Ibrahim (owner) |
| Vercel                                     | Hosting, environment variables, rollbacks          | Ibrahim (owner) |
| Supabase project HomeDesk                  | Database, sign-in, file storage, backups           | Ibrahim (owner) |
| Sentry                                     | Error and uptime monitoring (docs/sentry-setup.md) | Ibrahim (owner) |
| Resend, MSG91, domain registrar            | Email, SMS, custom domain                          | Not set up yet  |

The builder (Claude) works through these with the owner's connected access and never holds passwords or keys.

## Roll back a bad deploy (app only)

Allowed without asking first in a Sev1 (another company's data visible, data lost, money wrong, secret exposed); tell Ibrahim at once.

1. Vercel, project `homedesk`, Deployments.
2. Find the last deployment marked Ready that was good (the one before the bad merge).
3. Open its menu and choose **Instant Rollback** (or **Promote to Production**).
4. Check https://www.homedesk.in/sign-in loads and a demo sign-in works.
5. Revert the bad pull request on GitHub so the next merge does not bring it back.

A rollback of the app does **not** undo database migrations. If the bad change included a migration, the fix is a new migration (never edit an applied one, §19.2), approved as Tier C.

## Restore the database

Never without Ibrahim's written approval (project rules). Restoring replaces data.

1. Supabase, project HomeDesk, Database, Backups.
2. Point-in-time recovery is **not on yet** (paid add-on, needed before the first real company, §19.3). Until then only the daily backups the plan includes are available.
3. Preferred: restore into a **new** project first, compare row counts and a sample of records with the live one, then decide.
4. Write in docs/incidents.md what was restored, to which time, how long it took, and what data between the backup and the incident was lost.

**Restore drill:** before go-live and at least yearly, restore a backup into a separate project, check counts and samples, and record the time taken here. Not done yet (needs a paid project, waiting for Ibrahim).

## Rotate a secret

1. Make the new value where it is issued (Supabase API settings, Resend, Sentry, a fresh random string for `CRON_SECRET`).
2. Vercel, project `homedesk`, Settings, Environment Variables: replace the value for Production. The Preview environment holds no live keys (DL-5218).
3. Redeploy the latest production deployment so it picks up the new value.
4. Revoke the old value where it was issued.
5. If the secret was exposed, record a Sev1 in docs/incidents.md.

Supabase's service key is used only on the server; never paste it into chat, git or the browser.

## Product Admins of the console

The Product Admin Console (standard 8.1 section 24) has its own accounts. No page adds one (DL-5600).

1. Add, remove or reset one only by a reviewed database change that runs `app.console_add_product_admin(name, email)`, `app.console_remove_product_admin(email)` or `app.console_reset_product_admin(email)`. The email address never goes into this repository: the owner gives it privately and the change is run with his go-ahead.
2. The person gets one email with a set-up link: one use, 24 hours. It sets the password and the authenticator app and shows 10 backup codes once. Then they sign in with every step.
3. Lost phone and codes: another Product Admin starts a new set-up on the Product Admins page, or step 1's reset. Both end the person's open console sessions.
4. The Product ID: the owner reads it in Supabase, Table Editor, `product_identity`. Never copy it into a chat, a file, a ticket or a log, and never select it in a shared session.
5. "Sign-in is locked" email: the lock ends by itself after 30 minutes. If it was not one of the Product Admins, look at Console activity after the next sign-in.
6. No code email arrives: check email delivery first. Waiting console emails go out again with the every-minute alerts job.

## The app is slow or the database is busy

1. Supabase, Database, Query Performance: look for one query using most of the time.
2. Scheduled jobs: `select jobname, schedule, active from cron.job;` and the last runs in `cron.job_run_details`. The every-minute job normally finishes in a few milliseconds when nothing is due (DL-3600).
3. Vercel, Observability: slow routes. Compare with the speed gate numbers in CI (tests/acceptance/speed-trips.spec.ts).

## An alert says a scheduled job failed or is late

1. The alert names the job, the part and an error code (DL-5213). The error text stays in the database: `select job, part, about_company, error_code, error_message, times, last_at from app.job_failures order by last_at desc;`
2. "Late" means no good run inside the job's allowed gap: `select * from app.jobs_late();`. If every job is late, the scheduler itself has stopped: check Supabase, project HomeDesk, Integrations, Cron.
3. Fix the cause. The next run picks the work up again; nothing needs to be replayed by hand.

## An alert says the site is down

1. Open https://www.homedesk.in/api/health. It says which part is not well: `database`, `scheduler` (the every-minute job has not run for 10 minutes) or `reports` (failure alerts have not reached Sentry for 2 hours).
2. No answer at all: check Vercel's status and the latest deployment, and roll back if it is the cause.
3. `database` false: check Supabase's status and the project's health page.
