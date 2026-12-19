# Progress

Standard 6.1 §20 (DL-3652). What works today, how to try it, and what the owner must provide next. Updated 12 Dec 2026.

## What works

All of Phases 1 to 4 are built and on `main`, running on the hosted sandbox with the Demo Healthcare company:

- **Orders and leads:** first entry, pending leads with live timers and daily auto-cancel, workspaces with their own stages and rules, the Today board, delay alerts, order uploads, complaints and redo trips, announcements.
- **Field staff (phone):** today's and upcoming jobs, route, location, checklist photos, cash collection and handover.
- **Customers:** patient/customer directory, structured addresses, customer location link with map preview, booking link and appointments, tracking and rating pages.
- **Money (recorded, never moved):** payments and cash, Pay Later, delivery payment modes, driver pay, incentives and the incentive calculator, memberships and prepaid wallet, loyalty points, vouchers, referrals.
- **Company admin:** Settings, roles and permissions, branches (own word, ID, email, head, formats), branch hours and holidays, staff documents, SMS options, retention clean-up, company download.
- **Platform (HomeDesk's own staff):** company onboarding, setup wizard, plans and module switches, company states, Support access.
- **Standard v4.1/6.1 work so far:** one-time key on every save, company profile and regional settings, phones stored with country code, link codes, sign-in rules, audit trail, notifications, speed work (loading screens, one-query permissions, lighter checks, scheduled-job load cut).

## Standard 8.1 section 25: how the app feels (in progress, 16 Dec 2026)

Goal: every screen shows grey blocks shaped like the page at once, never jumps, answers every tap at
once, and updates only what changed. Not merged: each part is a pull request waiting for Ibrahim's
click-test. Details and measures: docs/perf-feel.md.

- Step 1 done: screens and existing parts listed for Ibrahim.
- Step 2 built (pull request open): the six shared parts (loading blocks, images that fade in,
  busy buttons, change-first-then-save with roll back, live lists and tables, floating messages).
- Step 3 (one pull request per area, 12 areas): area 1 Home, daily sheet, Dashboard and Search built
  (pull request open, waiting for click-test).
- Step 3 (one pull request per area, 12 areas): area 1 Home, daily sheet, Dashboard and Search, and
  area 2 Leads and Follow-ups, built (pull requests open, waiting for click-test).
- Step 3 in progress: one pull request per area (12 areas). Area 3 (orders board, job sheet,
  new entry, dispatch, batches, recycle bin, uploads, Appointments) built (DL-4912).
- Step 3 in progress: one pull request per area (12 areas). Area 4 (customers directory, record,
  import, flag types) built (DL-4913).
- Step 3 in progress: one pull request per area (12 areas). Area 5 (money screens: loading
  shapes and busy buttons; money is never shown as saved early) built (DL-4914).
- Step 3 in progress: one pull request per area (12 areas). Area 6 (earnings, driver pay,
  promoter pay: loading shapes and busy buttons; pay never shown early) built (DL-4915).
- Step 3 in progress: one pull request per area (12 areas). Area 7 (staff, roles, branches,
  documents, activity, my profile, setup) built (DL-4916).
- Step 3 in progress: one pull request per area (12 areas). Area 8 (all Settings screens:
  loading frame, busy Save buttons) built (DL-4917).
- Step 3 in progress: one pull request per area (12 areas). Area 9 (reports, ratings,
  complaints, announcements) built (DL-4918).
- Step 3 in progress: one pull request per area (12 areas). Area 10 (field phone screens:
  buttons stay busy until the next step shows) built (DL-4919).
- Step 3 in progress: one pull request per area (12 areas). Area 11 (customer link pages and
  photos fade in without moving the page) built (DL-4920).
- Step 3 in progress: one pull request per area (12 areas). Area 12 (sign-in pages and the
  Super admin console) built (DL-4921).
- Step 4 done (lab numbers, docs/perf-feel.md): in-app clicks faster on 4G where a screen has its
  own loading shape. First paint on a first 4G visit swung between about 0.55 s and 0.9 s by chance
  (a race with React's batched reveals, not the new loading files); fixed by showing the product
  mark and name in the loading frame (DL-4902); re-measured (run 49893869102): steady at about
  0.59 s on 4G. Home layout shift 0.101 and slow
  Customers/Settings full load are open items.

## How to try it

1. Open https://homedesk-gray.vercel.app/sign-in (Vercel may ask you to sign in to Vercel first, because deployment protection is on).
2. Sign in as `DEMO` (Owner of Demo Healthcare). The password is held by Ibrahim; it is never written in the repository.
3. Every pull request also gets its own preview link in the pull request's checks.

## What the owner must provide next

| Item                                                                    | Why                                                                                     | Needed by                      |
| ----------------------------------------------------------------------- | --------------------------------------------------------------------------------------- | ------------------------------ |
| Make the GitHub repository private                                      | Standard §1.2; the code is public today                                                 | Now (Ibrahim said yes, 12 Dec) |
| Sentry DSN in Vercel (`SENTRY_DSN`, `NEXT_PUBLIC_SENTRY_DSN`)           | Error monitoring stays off until it is added (docs/sentry-setup.md)                     | Before pilot                   |
| Resend account, sending domain, SPF/DKIM/DMARC                          | Email codes and notices (docs/email-setup.md); email two-factor stays hidden until then | Before pilot                   |
| Supabase Auth: sign-ups off, leaked-password protection, rate limits    | §2.5 hardening (docs/supabase-auth-settings.md)                                         | Before pilot                   |
| Branch protection on `main` and Dependabot                              | §18.2 required checks                                                                   | Before pilot                   |
| Vercel Pro                                                              | Hobby plan is for personal use; longer download time limit; Speed Insights              | Before the first real company  |
| Point-in-time recovery and a restore drill                              | §19.3 (docs/runbook.md)                                                                 | Before the first real company  |
| Separate preview database                                               | Previews share the sandbox today (docs/environments.md)                                 | Before the first real company  |
| VAPID keys                                                              | Push notifications                                                                      | When push is wanted            |
| MSG91 and DLT registration                                              | SMS (docs/sms-setup.md)                                                                 | When SMS is wanted             |
| Custom domain                                                           | Removes the Vercel sign-in prompt on the live link                                      | Before pilot                   |
| Outside security review and legal review of consent and privacy wording | Phase 4 go-live gate, §21                                                               | Before the first real company  |
| Remove demo data from production, change the DEMO password              | §14, §21                                                                                | Before the first real company  |

The full go-live list is docs/pre-pilot-checklist.md.
