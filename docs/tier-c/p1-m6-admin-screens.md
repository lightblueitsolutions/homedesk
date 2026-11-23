# P1-M6 Tier C review cards: company admin screens

Cards from the admin screens thread (staff, roles, branches, company settings, activity log). Decisions: DL-180 to DL-187. Tests: 95 new database tests (90_admin_screens: two-company separation, who may manage whom, last Owner, append-only log), all 3,951 database tests passing, unit tests for the screen logic, and the browser gates (no checkboxes, no sideways scrolling, accessibility) on every new page.

```
TC-P1M6-01  ·  Who may give which role (staff guard and account actions)
Phase list item: Phase 1, item 1 (login and permissions)
Area: Database permission rule

What changes
A new rule decides which roles a person may give: the Owner any role;
a branch manager only roles below them (never Owner or Branch Manager,
and only permissions they hold or that the built-in front-line roles
carry). The existing guard on staff rows and the existing account
actions (unblock, disable, reset, sign out everywhere) now use it.

What could go wrong
- A branch manager makes someone (or themselves) more powerful than
  they are, or acts on a person above them.
How we guard against it
- The rule is checked in the database on every write path; tests try
  Owner, Branch Manager and a custom role with "Anonymise
  customer" as a branch manager, and all are refused; Cashier works.
- A missing permission counts as "not covered" (a bug found and fixed
  while testing: it was counted as covered).

Can it be undone?
Yes, by restoring the earlier guard functions; no data changes.

Recommendation
Approve.
```

```
TC-P1M6-02  ·  A company always keeps one Owner
Phase list item: Phase 1, item 1 (login and permissions)
Area: Database rule (new trigger on staff rows)

What changes
Disabling, or changing the role of, the last active Owner is refused,
from every path including HomeDesk support.

What could go wrong
- A company is locked out of its own settings.
- Two Owners disabling each other at the same moment both succeed.
How we guard against it
- The trigger locks the company row first, so two such changes run one
  after the other and the second is refused. Tested: last Owner refused,
  with a second Owner allowed, support refused too.
- An Owner stepping down themselves needs another Owner who is active
  and has a sign-in (after review, DL-187). Tested both ways.

Can it be undone?
Yes, the trigger can be dropped; no data changes.

Recommendation
Approve.
```

```
TC-P1M6-03  ·  Admin door: save staff, roles, branches and company settings
Phase list item: Phase 1, items 1 and 2 (permissions, row level security)
Area: New server-only database functions

What changes
One server-only door (admin_action) and five functions behind it. Each
checks the session, the company and the permission itself, writes, and
is recorded in the activity log with old and new values. Direct calls
by signed-in people or the public are revoked.

What could go wrong
- Someone edits another company's staff, roles or branches.
- A branch manager changes Owner-only branch fields or company settings.
- A built-in role is edited, or a role in use is switched off.
How we guard against it
- Every function reads the company from the session, never from the
  request. Tests: another company's Owner is refused on staff, roles
  and branches; usernames stay unique across companies.
- Branch manager limits (DL-184) and company settings (Owner only,
  currency and time zone untouched, DL-183) tested.
- Built-in roles cannot be edited (copy first); a role with active
  staff cannot be switched off.

Can it be undone?
Yes, the functions can be dropped; every change they made is in the
activity log.

Recommendation
Approve.
```

```
TC-P1M6-04  ·  Two reads for the screens: roles overview and activity log page
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Database reads

What changes
admin_roles_overview lists the caller's company roles with "may I give
it" and staff counts, only for the Owner or people with "Manage staff".
activity_log_page reads one page of the log as the signed-in person, so
existing row level security decides what they see.

What could go wrong
- Another company's roles or log entries are shown.
- A receptionist sees the role list or the log.
How we guard against it
- The roles read filters by the caller's company and permission;
  tested for Owner, branch manager and receptionist.
- The log read runs as the caller (row level security applies); tested
  for two companies, paging and page size. The log stays append-only
  (update and delete refused, tested).

Can it be undone?
Yes, both reads can be dropped.

Recommendation
Approve.
```
