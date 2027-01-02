# Runbook

Standard 6.1 §19.3 (DL-3651). What to do when something goes wrong. Plain steps a person with the right account can follow. Incidents are recorded in docs/incidents.md; that file also has the runbook for database logs that could hold passwords.

## Who holds each account

| Account                                    | Used for                                           | Held by         |
| ------------------------------------------ | -------------------------------------------------- | --------------- |
| GitHub organisation `lightblueitsolutions` | Code, pull requests, CI                            | Ibrahim (owner) |
| Vercel                                     | Hosting, environment variables, rollbacks          | Ibrahim (owner) |
| Supabase project HomeDesk                  | Database, sign-in, file storage                    | Ibrahim (owner) |
| Sentry                                     | Error and uptime monitoring (docs/sentry-setup.md) | Ibrahim (owner) |
| Zoho CPaaS                                 | Email (docs/email-setup.md)                        | Ibrahim         |
| MSG91, domain registrar                    | SMS, custom domain                                 | Not set up yet  |

The builder (Claude) works through these with the owner's connected access and never holds passwords or keys.

## Roll back a bad deploy (app only)

Allowed without asking first in a Sev1 (another company's data visible, data lost, money wrong, secret exposed); tell Ibrahim at once.

1. Vercel, project `homedesk`, Deployments.
2. Find the last deployment marked Ready that was good (the one before the bad merge).
3. Open its menu and choose **Instant Rollback** (or **Promote to Production**).
4. Check https://www.homedesk.in/sign-in loads and a demo sign-in works.
5. Revert the bad pull request on GitHub so the next merge does not bring it back.

A rollback of the app does **not** undo database migrations. If the bad change included a migration, the fix is a new migration (never edit an applied one, §19.2), approved as Tier C.

## Nightly backup

What it does: DL-5230..5234. The copies are in Vercel, Storage, `homedesk-backups` (private, Mumbai): one folder a night under `database/`, and one copy of each stored file under `files/`. They are locked; without the passphrase nobody can open them, the builder and Vercel included.

Settings (Vercel, project `homedesk`, Settings, Environment Variables, Production only):

| Name                         | What it is                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------------- |
| `BACKUP_PASSPHRASE`          | Made and kept by the owner in a password manager, at least 20 characters. Never sent to anyone |
| `BLOB_READ_WRITE_TOKEN`      | Added by Vercel when the store was made                                                        |
| `POSTGRES_URL_NON_POOLING`   | Added by the Supabase link                                                                     |
| `BACKUP_PRACTICE_PUBLIC_KEY` | Only during a practice restore; remove it afterwards                                           |

- Did it run? `select started_at, finished_at, ok, database_saved, table_count, row_count, files_copied, files_waiting, first_waiting, error_code from app.backup_runs order by started_at desc limit 5;`
- Could it be loaded? Each good night has a second line, `restore-test/<night>`: the copy was loaded into temporary tables, counted and its links followed (DL-5269). `ok` means proven. An `error_code` that starts with `not_proven_` means that a limit stopped it: nothing is known about that copy, look at the next night. Any other code means that the copy could not be put back as it is: treat it like a failed backup. No such line means that the structure changed after the copy was taken.
- **Changing the passphrase:** keep the old one for 30 days, because older nights still need it (the restore asks for both). The next runs copy every stored file again under the new one by themselves.
- **Passphrase lost:** the copies made with it can never be opened. Set a new one the same day and redeploy; the next runs copy everything again.
- **After setting or changing it:** once the next night is good, open it with the passphrase from the password manager (step 3 below). That is the only proof that the saved passphrase and the one in the settings are the same.

## Restore a backup

Never without Ibrahim's written approval (project rules). It never goes over the live database: it goes into a **new, empty** project, is compared there, and only then does the app move to it.

1. Find the night: the newest folder under `database/` that has a `contents.json.hdb`.
2. Check out the commit that was live that night and apply its migrations to the new project (`supabase db push`). Set its sign-in settings as in docs/supabase-auth-settings.md, sign-ups off above all: they are not in a backup.
3. On a computer with Node 22.18 or newer and psql: `node scripts/restore-backup.mjs store --check` opens the backup and counts its rows without changing anything. It asks for the passphrase.
4. `DATABASE_URL=<new project> node scripts/restore-backup.mjs store` loads it and compares every table. It stops by itself if the database is not empty or the structure differs. It also switches the new project's scheduled jobs off.
5. `node scripts/restore-backup.mjs store --files` puts the stored files back (needs the new project's `NEXT_PUBLIC_SUPABASE_URL` and `SUPABASE_SECRET_KEY`).
6. Secrets in the database's vault, if any, are entered again by hand.
7. Only when the new project becomes the live one: `select cron.alter_job(jobid, active := true) from cron.job;`. Leave them off in a practice project.
8. Write in docs/incidents.md what was restored, to which time, how long it took, and what data between the backup and the incident was lost.

Supabase's own daily backups (Supabase, project HomeDesk, Database, Backups) are a second way. Point-in-time recovery is not on (paid add-on, not taken).

**Practice restore:** before go-live and at least yearly. Make a throwaway key pair (`practiceKeys()` in src/core/backup/seal.ts), put the public half in `BACKUP_PRACTICE_PUBLIC_KEY`, redeploy, and after the next night restore with the private half in `BACKUP_PRACTICE_PRIVATE_KEY`. It opens the database of that night and the files copied since; files copied earlier open only with the passphrase. CI also backs up, empties and restores a full database on every change (tests/database-app/backup.test.ts).

| Date | What was restored | Result |
| ---- | ----------------- | ------ |

## Rotate a secret

1. Make the new value where it is issued (Supabase API settings, Zoho CPaaS, Sentry, a fresh random string for `CRON_SECRET`).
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

## An alert says the nightly backup failed or is late

1. Read the error code with the query under "Nightly backup". It is tried again every hour, so one failure followed by a good run needs nothing.
2. `backup_not_set_up` or the notice "not set up": a setting in the table above is missing, or the passphrase is shorter than 20 characters.
3. `files_waiting`: the database is safe, but some stored files could not be copied yet. If the number does not fall from hour to hour, look at `first_waiting` (bucket and file number) in `storage.objects`: a file that is listed there but cannot be read stops every night from being good.
4. A certificate error (`SELF_SIGNED_CERT_IN_CHAIN` or similar): Supabase has changed its root certificate; put the new public one in src/core/backup/ca.ts.

## An alert says the site is down

1. Open https://www.homedesk.in/api/health. It says which part is not well: `database`, `scheduler` (the every-minute job has not run for 10 minutes) or `reports` (failure alerts have not reached Sentry for 2 hours).
2. No answer at all: check Vercel's status and the latest deployment, and roll back if it is the cause.
3. `database` false: check Supabase's status and the project's health page.
