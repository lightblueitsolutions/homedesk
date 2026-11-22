# P1-M1 Tier C review cards: core schema and tenant separation

Draft cards from the core schema thread, for the lead's P1-M1 review pack. Pull request: #3. Not merged.
Updated 22 Nov 2026 after the security review: every finding fixed, each with a test that failed first (DL-021).

```
TC-P1M1-01  ·  The core records of every company
Phase list item: Phase 1, item 1 (first part)
Area: Schema

What changes
HomeDesk gets its foundation records: companies (tenants) and their settings,
branches, workspaces, roles and permissions, staff, the activity log, bell
notifications and phone push sign-ups. Every record carries the company it
belongs to from day one. Your own requests are included: a "Pending leads"
switch per workspace, a daily auto-cancel time for pending first entries
(3:00 AM unless the company changes it), and a company switch for "only the
assigned field person may complete and take payment". Every company also gets
a 10-digit organisation ID: random, unique, never changed, seen only by its
Owner and by super admins. It is not used to sign in; staff still sign in with
their username alone.

What could go wrong
- A record ends up linked to another company's branch or staff.
- Something is deleted by mistake and history is lost.
- A setting only you should change (currency, time zone) is changed by a client.
How we guard against it
- Every link between records also checks the company, so a cross-company link
  is refused by the database itself.
- No staff, branch, workspace, role or setting can be deleted. Staff who leave
  are disabled; lists are switched off, not removed.
- Currency, time zone and phone country code: super admin only. Legal name:
  super admin only. Built-in roles cannot be edited.
- The organisation ID is drawn by the database at random and refused if
  anyone tries to change it.
- Once a link (a role's permission, a branch's workspace, a manager or a
  staff member's branch) is made, it cannot be pointed at something else;
  it can only be switched off.

Tested
819 automatic database tests pass, including 56 rule tests (who may change
what, 10-workspace limit, one level of child branches, status changes,
organisation ID format, uniqueness, randomness and lock) and 23 tests for the
security review fixes.

Can it be undone?
Yes, with effort: new tables can be changed by later migrations; nothing is
live yet.

Recommendation
Approve. Matches Phase 1 sections 3.2, 4.2 to 4.6, 5.1 and your requirements
(including the organisation ID, DL-020).

Try it
Nothing to click yet: screens arrive with login (next step).
```

```
TC-P1M1-02  ·  Each company sees only its own data
Phase list item: Phase 1, item 2 (and the super admin path of item 3)
Area: Tenant separation

What changes
The database itself decides what each signed-in person can see and change:
only their own company, and inside it only the branches they work in or
manage (a parent branch manager also sees its child branches). Owners see
every branch. Signed-out visitors see nothing. Light Blue super admins see
all companies through their own separate check, never through the master key.

What could go wrong
- A staff member sees another company's data.
- A branch manager sees a branch they are not assigned to.
- A locked or disabled user keeps seeing data.
How we guard against it
- Separation test on every change: with two companies loaded, five different
  users try to read, add, change, move and delete the other company's records
  in every table. All attempts must be refused or the build fails. Each "add"
  attempt copies a real record of the user's own company with only the
  company swapped, so it can only be stopped by the separation rule itself,
  not by some other rule. Owners must also still see all of their own
  company's records, so a broken check cannot pass by hiding everything.
- A new table with no separation test fails the build automatically.
- Locked and disabled users belong to no company, so they see nothing.

Tested
382 separation checks, 105 structure checks, branch-scope checks: all pass.
We also broke rules on purpose to prove the tests catch it: they did.

Can it be undone?
Yes, easily: the rules can be tightened or changed later.

Recommendation
Approve. Matches Build Brief 3.3 and Playbook 10.1.

Try it
Nothing to click yet.
```

```
TC-P1M1-03  ·  Roles and the default permission table
Phase list item: Phase 1, item 5
Area: Login and permissions

What changes
Every company starts with six fixed roles: Owner, Branch Manager,
Receptionist, Cashier, Verifier, Field Staff, with exactly the permissions of
Phase 1 section 4.6. The Owner always has everything. To change a role, the
Owner copies it. Two choices filled gaps: "See all branches" is Owner-only,
and with rating visibility "By role", Owner and Branch Manager see ratings.
Whether drivers may record payment is set per driver role, as you asked.

What could go wrong
- A role gets more power than the table says.
- A branch manager makes someone an Owner.
- A branch manager takes over the Owner's account by changing the Owner's
  email or phone (found in review, now fixed).
How we guard against it
- The permission table is typed into the tests separately: every one of 33
  permissions is checked for every role (243 checks).
- Only the Owner can give the Owner or Branch Manager role, or any role that
  copies them or carries staff, settings or all-branch powers; nobody can
  change their own role.
- Only the Owner can edit an Owner or a Branch Manager (including email and
  phone). When anyone else changes a person's email or phone, that person
  gets a notification.
- Only the Owner can decide whose approval a new staff member's incentives
  need; anyone else adding staff gets the safe default.

Tested
243 permission checks pass, including a Receptionist copy with Dispatch off,
plus review-fix tests for each of the cases above.

Can it be undone?
Yes, easily.

Recommendation
Approve.

Try it
Nothing to click yet.
```

```
TC-P1M1-04  ·  The activity log can never change
Phase list item: Phase 1, item 15
Area: Schema

What changes
Every change to company settings, branches, workspaces, roles and staff is
written to the activity log automatically: who, when, from which internet
address, old value and new value. Owners see all of it; branch managers see
their branches only.

What could go wrong
- Someone edits or deletes the log to hide a change.
How we guard against it
- The database refuses every edit, delete and wipe of the log, even from the
  server and the database owner. Nobody can write to it directly either.
- The internet address is taken only from what the hosting network itself
  adds, never from what the visitor's browser claims. When a request comes
  through HomeDesk's own server, the server passes the visitor's address in
  with a secret signature that only HomeDesk's trusted database functions can
  make; a signed-in user cannot fake it any other way.
- Email, phone and organisation ID values are never copied into the log; the
  log shows that they changed, with the value hidden.

Tested
Edit, delete and wipe attempts are refused; a faked internet address is
ignored (10 tests for the server-passed address, including four ways of faking
it); hidden values never appear (automatic tests).

Can it be undone?
No, by design: log rows are kept forever.

Recommendation
Approve.

Try it
Nothing to click yet.
```

```
TC-P1M1-05  ·  Demo Healthcare starting data
Phase list item: Phase 1, item 16
Area: Schema

What changes
The sandbox company Demo Healthcare Private Limited (rupees, India time,
"Patient") with two branches (Central Clinic and its North Collection Centre),
three workspaces (Pharmacy delivery with Pending leads on, Lab sample
collection, Injection visit), one person per role plus a delivery driver. A
second test company exists only for separation tests. Passwords are not in
the data; sign-ins are added by the login step.

What could go wrong
- Test data reaches a real company.
How we guard against it
- The test company is used only in test databases, never released to real
  clients. Demo details live only in the seed files, never in the product.

Tested
Loads twice without errors; all tests run on top of it.

Can it be undone?
Yes, easily: it is a disposable sandbox.

Recommendation
Approve.

Try it
Nothing to click yet.
```
