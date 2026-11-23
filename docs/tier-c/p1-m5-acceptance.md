# P1-M5 Tier C review cards: fixes from the Phase 1 acceptance run

Cards from the acceptance thread (build step 12). Decisions DL-170 to DL-174. Report:
docs/acceptance/phase-1.md.

```
TC-P1M5-20  ·  Job sheet shows who is on the job and who moved it, for every staff member
Phase list item: Phase 1, item 2 (row level security) and item 5 (roles)
Area: One database read (no table, policy, permission or write changes)

What changes
The job sheet read (job_sheet) takes the names of the assigned team and of whoever made each
stage change from the staff directory (name and role only) instead of the staff table, which a
receptionist or field person may not read. Nothing else in the read changes.

What could go wrong
- More names are shown than before.
- Another company's staff names appear.
How we guard against it
- The staff directory already gives every staff member each colleague's name and role (DL-154);
  no phone, email or other detail is added.
- The directory is limited to the reader's own company; the job itself still passes row level
  security, so a job the person may not open returns nothing (tested with the other company).
- The read stays "security invoker" (runs with the reader's own rights); a test checks it.

Tested
6 database tests (90_acceptance_job_sheet_names) and all 3,866 database tests pass; the
acceptance browser flow checks the receptionist sees the field person's name.

Can it be undone?
Yes: the earlier version of the read can be restored from its migration; no data changes.

Recommendation
Approve.
```

```
TC-P1M5-21  ·  "No invoice for this job" asks for the reason it already required
Phase list item: Phase 1, item 10 (payments) and item 8 (correction entries)
Area: Money screen wording only (no database change)

What changes
The "No invoice" window labelled its only box "Note (optional)", but the database refuses to mark
a job as having no invoice without a reason. The box is now "Reason", marked required.

What could go wrong
- Nothing in the money rules changes; staff simply see that a reason is needed.

Tested
The acceptance run marks a job "No invoice" with a reason and completes it.

Can it be undone?
Yes, wording only.

Recommendation
Approve.
```

```
TC-P1M5-22  ·  The Phase 1 acceptance suite joins the browser gates
Phase list item: Phase 1, item 2 (separation tests) and the build gates
Area: Test configuration (playwright.config.ts)

What changes
A third browser test group, "acceptance", runs Ibrahim's flow end to end, the six widths he
named on every screen, the company switches, the 3 AM auto-cancel, separation and permission
spot checks. It runs only after every existing gate has finished, because it changes data (it
switches settings in the separation-test company and puts them back). Existing gates are unchanged.

What could go wrong
- CI takes about 3 minutes longer (the auto-cancel check waits for the database schedule).
- A gate failure skips the acceptance group (it depends on the gates), so a red gate hides it.
How we guard against it
- Nothing is weakened or skipped: the four tests for screens not yet built are marked as
  expected failures and turn red the day the screens exist, as a reminder.

Tested
All 311 browser tests on a fresh local Supabase: 307 pass, 4 expected failures.

Can it be undone?
Yes: remove the group from the configuration.

Recommendation
Approve.
```
