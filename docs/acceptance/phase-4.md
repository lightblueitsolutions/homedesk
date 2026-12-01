# Phase 4 acceptance and regression (step 10, builder part)

Run on 30 Nov 2026 against PR 75 (Phase 4 steps 1 to 9, with `main` merged in up to PR 82), on a fresh local database with Demo Healthcare and the separation-test company (two tenants). GitHub CI could not run: Actions refuses to start jobs until billing is fixed (DL-1545).

**Verdict: the builder's part of step 10 passes.** The outside security review and the go-live gate (step 11) are Ibrahim's and are not done.

## Results in numbers

| Run                                                                 | Result                                                |
| ------------------------------------------------------------------- | ----------------------------------------------------- |
| Database tests, both tenants, every table (separation included)     | 9,342 in 64 files; 1 date-boundary failure, see below |
| Two-connection race checks                                          | 86 pass                                               |
| Unit tests, type check, lint, format, tick-box ban, language, build | all pass (707 unit tests, 28 Nov, no change since)    |
| Browser gates (`tests/e2e`, incl. platform console and `/export`)   | not run: needs CI or a full local Supabase stack      |

One failure is not Phase 4's: `89_earnings_speed` test 4 (Phase 2 earnings) expects jobs it creates over the last few hours to count as "this month". The run was at 02:25 on 1 Dec in the company's time zone, so some of them fell in November. It passed on 28 Nov and will pass again later in the day; PR 87 (DL-1810) has since fixed the test on main, and it is merged here (DL-1546).

## Phase 4 acceptance checklist (document 04, section 13)

| #   | Item                                                                                                           | Result | Where it is tested                                                                                                                                                                                                                                                             |
| --- | -------------------------------------------------------------------------------------------------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 1   | A Support user cannot change anything or download anything                                                     | Pass   | `99_p4_platform` (no write rule or door accepts Support; no stored file visible); `platform-console.spec`                                                                                                                                                                      |
| 2   | The onboarding page is not linked from any menu and refuses non-super-admin users                              | Pass   | `99_p4_onboarding` (door refuses Support, Owner); `platform-console.spec` (no menu link, page refuses)                                                                                                                                                                         |
| 3   | A setup link works once and expires after 24 hours                                                             | Pass   | `99_p4_onboarding` (24 hours); one-time use in `99_p4_platform` and `60_sign_in`                                                                                                                                                                                               |
| 4   | On Core, Leads, Loyalty and recurring orders are hidden everywhere, including menus, search and scheduled jobs | Pass   | `99_p4_modules_states` (records read-only, nightly points expiry and auto VIP skip); menu and Settings rows by `modulesOff` (loyalty, vouchers, delivery offers added 1 Dec); loyalty parts of the job sheet, Customer 360 and first entry hidden; search shows customers only |
| 5   | Overriding Loyalty on for a Core tenant shows it; off again makes its data read-only                           | Pass   | `99_p4_modules_states` section 1                                                                                                                                                                                                                                               |
| 6   | Downgrade on 15 Dec, monthly, paid until 31 Dec, takes effect on 1 Jan                                         | Pass   | `99_p4_modules_states` section 2                                                                                                                                                                                                                                               |
| 7   | A 3rd branch on a 2-branch plan is blocked                                                                     | Pass   | `99_p4_modules_states` section 3                                                                                                                                                                                                                                               |
| 8   | Read-only tenant cannot create a job; suspended staff cannot sign in; suspended tracking links stop            | Pass   | `99_p4_modules_states` section 4 (tests added 30 Nov for job creation and tracking links)                                                                                                                                                                                      |
| 9   | Removal needs the typed tenant name and leaves no rows in any tenant table or storage folder                   | Pass   | `99_p4_modules_states` section 7 (no rows left; files queued and removed by the scheduled file run)                                                                                                                                                                            |

## Go-live gate (document 04, section 11)

| Gate item                                                                 | Who               | State                                          |
| ------------------------------------------------------------------------- | ----------------- | ---------------------------------------------- |
| Two-tenant separation tests pass for every table and every storage folder | Builder           | Pass locally (`10_separation`, `00_catalogue`) |
| Outside security review                                                   | Freelancer        | Waiting for Ibrahim (DL-1545)                  |
| All review findings fixed or accepted in writing                          | Builder + Ibrahim | After the review                               |
| Demo tenant has run at least 30 days                                      | Ibrahim           | Waiting                                        |
| Ibrahim signs off every Tier C area in documents 01 to 04                 | Ibrahim           | Phase 4 cards waiting (DL-1545)                |

## Brief for the outside security review

Scope from document 04, section 11: tenant separation, login, permissions, public links (tracking, rating, booking, wallet) and file access. Where to look:

- **Tenant separation.** Row level security on every company table; `00_catalogue` fails if a table lacks it, `10_separation` probes every table from the other tenant. Server doors are `security definer` with `search_path = ''` and act as the caller's live session (`app.auth_act_as_session`).
- **Login and sessions.** `app.session_user_id()` is the one gate: it returns nothing for an ended, idle or code-pending session, or a paused company. Exception to review: the Owner of a company scheduled for removal keeps a download-only session (DL-1529). Page guard: `src/proxy.ts`.
- **Permissions.** `app.permission_scope`, `app.is_owner` (AI assistant sessions never count as Owner), Support twins of Super admin read rules (`app.p4_mirror_support_reads`), the company-state and module write guard (`a0_p4_write_guard`).
- **Public links.** Tracking (`/t/`), rating (`/r/`), customer location (`/l/`); each answers "not found" for a paused company. Booking and wallet pages land with later pull requests and must follow DL-1521.
- **File access.** Storage paths start with the company id; removal queues them (`app.p4_storage_removals`). The company download lists paths only.
- **Known accepted points.** Super admin views all tenant data without a view log (document 04, 3.1). The download-only Owner can still read through the data API (`docs/pre-pilot-checklist.md`).
