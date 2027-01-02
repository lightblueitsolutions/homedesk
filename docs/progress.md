# Progress

Standard 6.1 §20 (DL-3652). What works today, step by step, how to try it, and what the owner must provide next.

The full list of every promise, with its state and proof, is docs/feature-ledger.md. Where this page and the ledger differ, the ledger is right.

Last verified: 25 Dec 2026, against `main` and the 25 Dec 2026 audit (DL-5303). The page of 12 Dec said every phase was built; that was wrong for Phase 2.

Status words: **Built** (code and tests on `main`), **Partly built** (some of the step), **Not built** (tables at most, no feature). The "Code" column names a folder or file that a unit test checks exists (src/core/docs/progress.test.ts).

## Summary

| Phase                          | Built     | Partly | Not built                        | Acceptance and sign-off                                                               |
| ------------------------------ | --------- | ------ | -------------------------------- | ------------------------------------------------------------------------------------- |
| 1 Pilot slice                  | all steps | none   | none                             | Acceptance run once (docs/acceptance/phase-1.md, "not ready"), to re-run; no sign-off |
| 2 Growth and control           | 7 of 13   | none   | 6                                | Not run; no sign-off                                                                  |
| 3 Loyalty, offers and the rest | 16 of 17  | none   | acceptance                       | Not run; no sign-off                                                                  |
| 4 Multi-tenant business        | 9 of 11   | none   | 2 (outside review, go-live gate) | docs/acceptance/phase-4.md; no sign-off                                               |

## Phase 1: pilot slice

| Step       | What                                                                                                                                                                     | Status       | Code                       |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------ | -------------------------- |
| 1-12       | Core schema, sign-in and access, settings, customers, jobs and first entry, field and tracking, money and cash handover, earnings, messaging, Today board, company admin | Built        | src/modules/jobs           |
| Acceptance | Phase 1 acceptance run (findings A9 to A11 open)                                                                                                                         | Partly built | docs/acceptance/phase-1.md |

After the first run Phase 1 gained what its document still promised (P22-M4, DL-5900 to DL-5934): staff notes, full history and flags on the order; a page and one dispatch for a trip; orders, payments and ratings on the customer's page; orders in the search at the top; photos, own details and a time slot on a new entry; the workspace and location switches that had no setting; adding an outside driver from dispatch; the bell on the field screens, the call-back bell and the phone alert for new orders.

## Phase 2: growth and control

Decision DL-5304 (Ibrahim, 25 Dec 2026): unbuilt features are hidden; after the repairs, every missing step is built, leaderboards included.

| Step | What                                                                              | Status                                                                                                                                                                                                                                                                                                                 | Code                                                        |
| ---- | --------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| 1    | Schema, permission keys, settings columns                                         | Built                                                                                                                                                                                                                                                                                                                  | supabase/migrations/20261124000100_p2_schema_tables.sql     |
| 2    | Branch hours and holidays                                                         | Built                                                                                                                                                                                                                                                                                                                  | src/modules/branch-hours                                    |
| 3    | Leads and Follow-up list                                                          | Built                                                                                                                                                                                                                                                                                                                  | src/modules/leads                                           |
| 4    | Recurring orders                                                                  | Built. Approval cards TC-P22M7-01 and 02                                                                                                                                                                                                                                                                               | src/modules/recurring                                       |
| 5    | Pay Later                                                                         | Built                                                                                                                                                                                                                                                                                                                  | supabase/migrations/20261124900200_p2_pay_later_actions.sql |
| 6    | Payment profiles, driver payouts, tips                                            | Built                                                                                                                                                                                                                                                                                                                  | src/modules/driver-pay                                      |
| 7    | Incentive disputes and override, recurring incentive, leaver override             | Built. Approval cards TC-P22M8-01 to 06                                                                                                                                                                                                                                                                                | src/modules/earnings                                        |
| 8    | Next-step panel                                                                   | Built. TC-P22M9-01, docs/next-steps.md                                                                                                                                                                                                                                                                                 | src/modules/next-steps                                      |
| 9    | Win-back list, scorecards and leaderboards                                        | Built. The list: src/modules/leads. Rules: docs/win-back-and-scorecards.md                                                                                                                                                                                                                                             | src/modules/scorecards                                      |
| 10   | Delay alerts                                                                      | Built                                                                                                                                                                                                                                                                                                                  | src/modules/delay-alerts                                    |
| 11   | Insights dashboard                                                                | Built. Rules: docs/reports.md                                                                                                                                                                                                                                                                                          | src/modules/insights                                        |
| 12   | Reconciliation, month-end statement, morning briefing, Owner download at any time | Partly built: bill matching with its download (Money, Match bills), the morning briefing, the month-end statement (Reports). The company download with readable files is not built. Today the Owner can download the whole company as one data file from the Activity log page; a zip with readable files is not built |                                                             |
| 13   | Acceptance and sign-off                                                           | Not built                                                                                                                                                                                                                                                                                                              |                                                             |

## Phase 3: loyalty, offers and the rest

| Step | What                                                                   | Status                                       | Code                                                    |
| ---- | ---------------------------------------------------------------------- | -------------------------------------------- | ------------------------------------------------------- |
| 1    | Schema and permission keys                                             | Built                                        | supabase/migrations/20261128000100_p3_schema_tables.sql |
| 2    | SMS gateway and credits (sends nothing until MSG91 and DLT are bought) | Built                                        | src/modules/sms                                         |
| 3    | Loyalty points                                                         | Built                                        | src/modules/loyalty                                     |
| 4    | Vouchers, coupons, flash sales, VIP                                    | Built                                        | src/modules/vouchers                                    |
| 5    | Memberships and prepaid balance                                        | Built                                        | src/modules/memberships                                 |
| 6    | Referrals and promoter pay                                             | Built                                        | src/modules/referrals                                   |
| 7    | Free delivery, urgent surcharge, late compensation                     | Built                                        | src/modules/delivery-offers                             |
| 8    | Campaign results and reports 17, 18, 28                                | Built                                        | src/modules/campaign-reports                            |
| 9    | Booking link and Appointments                                          | Built (customer check by text waits for SMS) | src/modules/booking                                     |
| 10   | Complaints and redo visits                                             | Built                                        | src/modules/complaints                                  |
| 11   | Pin code areas, route batches, photo checklist, technician card        | Built                                        | src/modules/field-extras                                |
| 12   | Staff documents                                                        | Built                                        | src/modules/staff-documents                             |
| 13   | Announcements                                                          | Built                                        | src/modules/announcements                               |
| 14   | SMS options                                                            | Built (waits for SMS)                        | src/modules/sms-options                                 |
| 15   | Offline mode                                                           | Built                                        | src/modules/offline                                     |
| 16   | Retention clean-up                                                     | Built                                        | src/modules/retention                                   |
| 17   | Acceptance and sign-off                                                | Not built                                    |                                                         |

## Phase 4: multi-tenant business

| Step | What                                   | Status                                                  | Code                                                         |
| ---- | -------------------------------------- | ------------------------------------------------------- | ------------------------------------------------------------ |
| 1    | Schema                                 | Built                                                   | supabase/migrations/20261202500000_p4_schema.sql             |
| 2    | Super admin console and Support role   | Built (no Super admin account exists yet, audit OPS-01) | src/modules/platform                                         |
| 3    | Module switches                        | Built                                                   | supabase/migrations/20261202800000_p4_modules_and_states.sql |
| 4    | Onboarding                             | Built                                                   | supabase/migrations/20261202800100_p4_onboarding_setup.sql   |
| 5    | Setup wizard                           | Built                                                   | src/modules/setup                                            |
| 6    | Plans, overrides, branch limits        | Built (no prices set, DL-1503)                          | src/modules/platform                                         |
| 7    | Company states                         | Built (never triggered: no paid-until dates)            | supabase/migrations/20261202800000_p4_modules_and_states.sql |
| 8    | SMS price                              | Built (no price set, DL-1507)                           | src/modules/platform                                         |
| 9    | Map usage                              | Built                                                   | src/modules/platform                                         |
| 10   | Regression and outside security review | Not built                                               |                                                              |
| 11   | Go-live gate                           | Not built                                               |                                                              |

## Standards work

Standard 4.1 steps 2, 12b, 15, 16 and 18 are not done, step 17 is partly done. Standard 6.1 was last measured on 12 Dec 2026 (726 points: 300 done, 243 partly, 166 missing, 17 not applicable); a re-run is due after the parked pull requests are cleared (audit SCOPE-03). Repairs from the 25 Dec 2026 audit are in progress; what waits for Ibrahim is listed in docs/decisions-to-confirm.md.

Standard 8.1, sections built on 27 Dec 2026 (P22-M4, DL-5941 to DL-5946): 1.1 and 6.7 in part (the server key opens no table; its use while people work stays as Ibrahim's exception, DL-5946), 1.10 (one dated list of exceptions), 5.6 (a Super Admin's email), 5.7 (two-step sign-in for open sessions), 7.3 (the two IDs on My profile).

Repairs to orders, January 2027 (P22-M4): an order on hold keeps its place and an order kept for later ends with its next step (DL-5948, DL-5949); route batches name a later day, the Appointments calendar keeps a booking outside the hours, and the entry forms say what could not be kept (DL-5950, DL-5951, DL-5952).

## Standard 8.1 section 25: how the app feels (in progress, 16 Dec 2026)

Goal: every screen shows grey blocks shaped like the page at once, never jumps, answers every tap at
once, and updates only what changed. Approved by Ibrahim on card cmsg_018iPxArNKZrka8CPzWioQG1S4SbdvJF4euc9bEo6Sz71J
(19 Dec 2026) and merged as one change. Details and measures: docs/perf-feel.md.

- Step 1 done: screens and existing parts listed for Ibrahim.
- Step 2 done: the six shared parts (loading blocks, images that fade in, busy buttons,
  change-first-then-save with roll back, live lists and tables, floating messages).
- Step 3 done, all 12 areas (DL-4910..4921): Home, Leads, Orders, Customers, Money, Earnings,
  Staff, Settings, Reports, Field phone screens, customer link pages and photos, sign-in and the
  Super admin console.
- Step 4 done (lab numbers, docs/perf-feel.md): in-app clicks faster on 4G where a screen has its
  own loading shape. First paint on a first 4G visit swung between about 0.55 s and 0.9 s by chance
  (a race with React's batched reveals, not the new loading files); fixed by showing the product
  mark and name in the loading frame (DL-4902); re-measured (run 49893869102): steady at about
  0.59 s on 4G. Home layout shift 0.101 and slow
  Customers/Settings full load are open items.

## How to try it

1. Open https://www.homedesk.in/sign-in.
2. Sign in as `DEMO` (Owner of Demo Healthcare). The password is held by Ibrahim; it is never written in the repository.
3. The test link on a pull request shows the pages only: sign-in is switched off there (DL-5311).

## What the owner must provide next

Already in place (checked 25 Dec 2026): Sentry, email (moving to Zoho CPaaS, docs/email-setup.md), custom domain, Vercel Pro, Supabase Pro.

| Item                                                      | Why                                                               | Needed by                      |
| --------------------------------------------------------- | ----------------------------------------------------------------- | ------------------------------ |
| Make the GitHub repository private (with fewer test runs) | Planned at the end of the finish plan (audit SEC-01, COST-01)     | Before the first real company  |
| Outside security test and lawyer for privacy wording      | Phase 4 go-live gate (audit SEC-03, SEC-04)                       | Before real customer data      |
| Plan prices and SMS price                                 | Nothing can expire or be charged (DL-1503, DL-1507, audit BIZ-01) | Before the first paying client |
| Map provider choice (builder brings prices first)         | Free tiles may be cut off (audit DEP-01)                          | Before the second client       |
| Point-in-time recovery                                    | Backups (audit DATA-01)                                           | At the first paying client     |
| MSG91 and DLT registration                                | SMS features (docs/sms-setup.md)                                  | When a client needs SMS        |

The full go-live list is docs/pre-pilot-checklist.md.
