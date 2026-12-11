# Pre-pilot checklist

Things that must be done, by a person or with a paid plan, before the first real company uses HomeDesk. The builder could not do these without Ibrahim (money, dashboard access or his decision). Last checked 23 Nov 2026 by the merge thread.

## Needs Ibrahim's decision or money

| Item                             | Where                                  | What is needed                                                                                                                                       |
| -------------------------------- | -------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| Vercel Pro                       | Vercel, team settings                  | The Hobby plan is for personal use; a paid plan is needed before real clients.                                                                       |
| Demo password change             | HomeDesk, Account                      | The DEMO sign-in's password was shared in chat. Change it before any real company is added.                                                          |
| Outside security review          | Freelancer Ibrahim hires               | Required before go-live (Phase 4 gate).                                                                                                              |
| Email sending                    | Vercel, Environment Variables          | `RESEND_API_KEY` and `EMAIL_FROM` (steps in docs/email-setup.md). Until then no email is sent.                                                       |
| Deployment protection            | Vercel, project homedesk, Settings     | Today "all except custom domains" is protected, so homedesk-gray.vercel.app asks for a Vercel sign-in. Add a custom domain or change the protection. |
| `public.rls_auto_enable()` grant | Supabase (platform function, not ours) | Advisor warning only (DL-102). Revoking it needs a migration, which is Tier C and needs a card he approves.                                          |
| Leaked password protection       | Supabase, Authentication               | Advisor warning. Not used by HomeDesk (passwords are checked by HomeDesk, DL-030). Turn on only if the plan includes it.                             |

## Needs a person in a dashboard (no cost)

| Item                                   | Where                                                  | Value                                                                                         |
| -------------------------------------- | ------------------------------------------------------ | --------------------------------------------------------------------------------------------- |
| Branch protection on `main`, `release` | GitHub, repository settings, Branches                  | Require the four CI checks and the Tier C marker; no force-push; no direct pushes.            |
| Release branch for production          | Vercel production branch, Supabase production branch   | Point both at `release`, so `main` stops deploying straight to the hosted database.           |
| Supabase Auth settings                 | Supabase, Authentication                               | Sign-ups off and higher rate limits: docs/supabase-auth-settings.md.                          |
| `auto_explain`                         | Supabase support or Database settings                  | It is loaded with Supabase's default 10-second threshold. DL-030 asks for it off (see below). |
| `CRON_SECRET`                          | Vercel, Environment Variables (Production and Preview) | A long random value. Without it the nightly file clean-up refuses to run.                     |
| Preview environment variables          | Vercel, Environment Variables                          | The Supabase values exist for Production only, so preview deployments cannot sign in.         |
| Vercel firewall rate limit             | Vercel, Firewall                                       | See docs/supabase-auth-settings.md.                                                           |
| OpenStreetMap tile policy              | Field module                                           | Check the tile provider's terms before production traffic.                                    |
| Booking link robot check (optional)    | Cloudflare Turnstile (free account)                    | DL-1443: the link uses a hidden field and database limits; add Turnstile if misuse shows up.  |

## Before the first company removal (Phase 4 review, 28 Nov 2026)

- **Company download completeness.** `/api/export/company` streams for at most 60 seconds on the current Vercel plan. A company with a few hundred thousand rows could get a file that stops early (its last line is not `{"type":"end"}`), and the screen does not say so. Before any real company is removed, either confirm the file is complete (per-table row counts checked against the database), or split the download per table. Vercel Pro raises the time limit.
- **Download-only Owner (for the outside security review).** While a company is scheduled for removal, its Owner keeps a signed-in session limited by the page guard to the download. Through the database API with their own sign-in they can still read anything the Owner could read before; every change to company records is refused. Accepted because the Owner could already read everything; listed so the outside security review checks it.

## Checked and fine on the hosted sandbox (23 Nov 2026)

- All 25 migrations up to jobs are applied (`supabase_migrations` matches `supabase/migrations`).
- `log_statement` is `ddl`, `log_min_duration_statement` is `-1`, `pgaudit.log` is `none`. The one gap is `auto_explain` above: it logs only statements slower than 10 seconds and only their text, but DL-030 asks for it off.
- pg_cron is on and the job `homedesk-every-minute` (pending lead auto-cancel, pending lead reminders, delay alerts; DL-2832) runs every minute.
