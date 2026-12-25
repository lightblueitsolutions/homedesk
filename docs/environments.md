# Environments

Standard 6.1 §19.1 (DL-3650). Every place HomeDesk runs, what it is for, and which database and hosting project it uses. No secrets here: keys live only in Vercel and Supabase settings.

| Environment          | What it is for                                                                       | Database                                                                                                       | Hosting                                                                                              | Who can use it                                                     |
| -------------------- | ------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| Local                | A builder's own machine or container: code, tests, trying a change                   | Local Supabase (`supabase start`, Postgres 17) or the embedded Postgres recipe; empty until the seed files run | `next dev` or `next start` on the same machine                                                       | The builder only                                                   |
| CI                   | Every pull request: build, types, lint, unit tests, database tests, browser tests    | A fresh local Supabase started inside the GitHub Actions job, thrown away after the run                        | None (the app runs inside the job)                                                                   | Automatic                                                          |
| Preview              | One link per pull request, to look at a change before it lands                       | **The live database** (see the gap below)                                                                      | Vercel project `homedesk`, preview deployments                                                       | People with Vercel access (deployment protection is on)            |
| Production (sandbox) | The live product. During the build it holds only the Demo Healthcare sandbox company | Supabase project **HomeDesk**, Mumbai (`ap-south-1`)                                                           | Vercel project `homedesk`, region Mumbai (`bom1`), production branch `main`; https://www.homedesk.in | Demo sign-ins only; no real company until the Phase 4 go-live gate |

There is no staging environment and no second database, by the owner's decision (DL-5204, DL-5219): `main` is live. So every check runs on throwaway databases, locally and in CI, and must pass before anything reaches `main`.

## How changes reach each one

- **Code:** merging to `main` deploys to Vercel Production. Every pushed branch gets a preview.
- **Database:** merging to `main` applies new migrations to the hosted database through the Supabase GitHub integration (§19.2). Nobody runs SQL by hand in the dashboard. Seed files are never applied automatically; Demo rows are added by hand as described in docs/hosted-sandbox.md.
- **Scheduled jobs** (pg_cron) run only on the hosted database: `homedesk-every-minute` (pending leads, reminders, delay alerts, order auto-close; skips quiet minutes since DL-3600) plus the jobs listed in `app.job_expectations`. Vercel runs three more (`vercel.json`): phone alerts every minute, the check for failed or late jobs every 15 minutes, stored-file removal daily.

## Rules

- Previews use the live database (accepted risk, DL-5218). Use them only to look at a change with the Demo company, and never let one send a message to a real person.
- A pull request marked draft runs the quick checks only. Mark it ready to run the database and browser checks; the job "All gates" is green only when all of them ran and passed (DL-5200).
- One Vercel project per repository. `homedesk1` on Vercel is the old version 1, linked to a different repository (`homedesk-v1`); never change or delete it, and never link it to this repository.
- Secrets: Supabase keys, `CRON_SECRET`, and (when added) `RESEND_API_KEY`, `SENTRY_DSN`, VAPID keys live in Vercel Environment Variables. `.env.example` lists the names without values.

## Known gaps

- **Previews reach live data.** The owner chose to keep them connected (DL-5218). They must be cut off before the first real company goes live: remove the Supabase, email, push and scheduler keys from the Preview environment in Vercel.
