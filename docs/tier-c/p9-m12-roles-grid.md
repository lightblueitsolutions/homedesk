# P9-M12 Tier C review cards: roles grid (standard v4.1 step 12a)

Cards for standard v4.1 step 12a (sections 6.1, 6.3, 6.5). "P9" marks standard v4.1 work, not a
phase (DL-2505). Per-location module exclusions (6.4) are step 12b, a later pull request (DL-2950).
Decisions: DL-2950 to DL-2961.
Migration: 20261211800000_std_roles_grid.sql.
Tests: 49 database tests in 99_std_roles_grid; G7 fixture (20_permissions) and the earnings test
updated for DL-2953; 9 catalogue tests, 13 grid-rule tests and 5 screen tests; a browser test for
New role, Auto-View, the reports master switch and phone width; New role in the route gates.

```
TC-P9M12-01  ·  Nobody can give a role with rights they do not hold
Phase list item: Standard v4.1 step 12 (section 6.5, non-negotiable)
Area: Login and permissions

What changes
A manager (anyone but the Owner) can give a role, or manage someone who has
it, only if they hold every right in that role themselves. Before, managers
could give the built-in staff roles even when those held something the
manager lacked. As you chose, Branch Managers now also hold "Mark staff
pay settled", so they can still give the Cashier role.

What could go wrong
- A manager can no longer add or edit people they used to manage.
- A manager still gives a role with rights they lack.
How we guard against it
- Every built-in role except Owner and Branch Manager stays within a
  manager's rights (checked against today's data and tested).
- Tests: a custom role with a right the manager lacks is refused; Cashier
  and Field Staff are still given; taking one right away from the manager
  makes Cashier refused too; another company's roles are never given.

Tested
99_std_roles_grid (section 3), 90_admin_screens, 88_earnings.

Can it be undone?
Yes. The old rule can be put back by one change. The new "Mark staff pay
settled" right for Branch Managers can be taken away again (the database
adds it to each company's Branch Manager role).

Also note
"Mark staff pay settled" also covers marking promoter (referral) pay
settled, so Branch Managers can now do that too.

Recommendation
Approve.

Try it
Sign in as a Branch Manager, add a staff member: Cashier and Field Staff
are offered; a custom role with extra rights is refused.
```

```
TC-P9M12-02  ·  Reports can be given one at a time
Phase list item: Standard v4.1 step 12 (section 6.1, 6.3 reports)
Area: Login and permissions, exports

What changes
Six new rights: view and download for the points, offers and campaigns
reports. "Full access to all reports" (the old View reports plus Download
data) still opens every report, including reports added later. Nobody loses
access; new roles can now get one report without the rest.

What could go wrong
- Someone sees or downloads a report they should not.
- Someone loses a report they use today.
How we guard against it
- The database checks the master switch or the report's own right on every
  read and every download; download is a separate right (tested).
- Nobody gets the new rights by default except the Owner, and every role
  that had reports keeps them through the master switch.

Tested
99_std_roles_grid (section 4), 99_campaign_reports.

Can it be undone?
Yes. The new rights can be switched off; the master switch is unchanged.

Recommendation
Approve.
```

```
TC-P9M12-03  ·  New role editor: two steps, grid of switches
Phase list item: Standard v4.1 step 12 (section 6.3)
Area: Login and permissions (screens)

What changes
Roles now open in a grid: modules in rows, View / Create / Edit / Delete /
Approve / Export in columns, "More permissions" for finer rights and
limits, other switches, and a Reports section with "Full access to all
reports". Turning on any action turns on View; "Full access" shows On, Off
or "Some". A live count shows how many rights are on. New role has two
steps (Details, then Access) with a description, a pinned footer, a
"Discard changes?" question and a warning before saving an empty role.
"New" marks rights added after the role was last saved. Toggles only.

What could go wrong
- A switch saves a different right than its label says.
- Built-in roles get changed.
- The grid scrolls sideways on a phone.
How we guard against it
- The screen sends only rights from the list; the database checks again.
- Built-in roles stay view-only (screen and database, tested).
- Tests check every switch's rule; phone width is checked in the browser.

Tested
role-grid.test.ts, RoleGrid.test.tsx, role-grid.spec.ts, 99_std_roles_grid.

Can it be undone?
Yes. Screens only; saved roles are unchanged.

Recommendation
Approve.

Try it
Staff > Roles > New role.
```

```
TC-P9M12-04  ·  The list of rights lives in code
Phase list item: Standard v4.1 step 12 (section 6.1)
Area: Login and permissions

What changes
The list of every right, and where it sits in the grid, is now kept in the
code. The database keeps its copy only to check saved roles. "Redeem points"
can be limited to own jobs (Field Staff already had it that way, so a copy
of Field Staff could not be saved before).

What could go wrong
- The code list and the database list drift apart.
- A right goes missing from the grid and cannot be given.
How we guard against it
- A test fails when the two lists differ, or when any right has no place
  or no label in the grid.

Tested
catalogue.test.ts, 20_permissions, 99_std_roles_grid (sections 1 and 2).

Can it be undone?
Yes. No data changes.

Recommendation
Approve.
```
