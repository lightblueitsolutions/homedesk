# P2-M1 Tier C review cards: Phase 2 schema (step 1)

Cards from the Phase 2 step 1 thread. Pull request: draft #27, on main after the Today board (#24). Decisions: DL-200 to DL-215. Plan: docs/phase-2-plan.md. Changed after the independent review (reviews/p2-m1-pr27-schema-review.md): B1 the wallet rule checks the job's customer and the payment's kind and amount (card 04); B2 the desk reads only external drivers' payout lines (cards 02, 06); S2 filing a dispute locks the line (card 08); S3 declined next-step offers are stored (DL-214); S4 branch comparison uses the dashboard work's insights.compare_branches key, not a second one (DL-213); S5 write-off and the leaver override are the Owner only (card 03, DL-212); N1 to N3 smaller rules (DL-215).

This step adds the Phase 2 tables, settings, permission keys and the rules the database keeps by itself. It adds no screens and no actions: nothing writes the new tables until the step that owns them (DL-200, DL-202).

Tests: 180 Phase 2 schema tests (file 90) and a speed test (file 91: 20,000 jobs, leads, calls, follow-up items, wallet entries and payout lines, 5,000 plans and wallets; every read 0.1 to 11 ms), inside a full suite of 5,054 database tests in 33 files, all passing locally, plus 14 two-connection race checks. Two-company separation (file 10) and append-only checks (file 00) cover every new table; the permission table (file 20) covers the ten new keys. Written failing first: file 90 against main without the Phase 2 migrations gives "0 tests, failed".

```
TC-P2M1-01  ·  Phase 2 tables and the changes to Phase 1 tables
Phase list item: Phase 2, section 13 (all items)
Area: Database

What changes
24 new tables: branch hours and holidays, leads, follow-up items, lead calls,
recurring plans with their changes and calls, next-step rules and answers,
wallets and wallet entries, payment profiles and their rules, driver profile
assignments, driver payout lines, scorecard and delay alert settings, saved
reports, reconciliation runs and rows, downloads, incentive disputes and the
leaver override. Phase 1 tables change in four places: jobs accept the source
"Recurring" with a link to their plan and plan date; payments accept the
kinds "Pay Later settlement" and "Tip"; company settings get the Pay Later
switch and default limit, longest plan, win-back days; workspaces get
"Next-step panel compulsory".

What could go wrong
- A Phase 1 screen or report changes behaviour because of a new column or kind.
- A row points at another company's branch, customer or staff.
How we guard against it
- Every new setting starts at the value that keeps Phase 1 behaviour
  (Pay Later off, limit 0, panel not compulsory). Nothing writes the new kinds
  until steps 4 to 6.
- Every table has the company on every row and company-matched keys, so a row
  can only point inside its own company.

Tested
Structure tests, default rows for old and new branches, workspaces and
companies, two-company separation in both directions for every table, and the
full Phase 1 suite still passing.

Can it be undone?
Yes before real data (tables and columns can be dropped).

Recommendation
Approve.
```

```
TC-P2M1-02  ·  Who reads the Phase 2 records; nobody writes directly
Phase list item: Phase 2, sections 4 to 12 (visibility), Playbook 10.1
Area: Security, row level security

What changes
Signed-in users and even the server key can only read the new tables. Every
change will go through the reviewed actions each step adds behind its own
server-only door, as for jobs and money. Read rules per DL-203: leads by their
owner and lead managers of the branch; plans by the signer and the branch
desk; wallets by people who see all customers in full or handle cash; payout
lines by the driver, payout settlers (OW, BM, CA) and, for external drivers
only, the dispatching desk; downloads only by the person who asked.

What could go wrong
- Field staff read other people's leads or a customer's Pay Later balance.
- The desk reads a colleague's (staff driver's) pay.
- A rule checks each row with a slow function, so lists get slow at scale.
How we guard against it
- Read-only rights checked by test on all 24 tables; read rules tested per
  role (Owner, Branch Manager, Receptionist, Cashier, Verifier, field staff).
- Each rule works out the user's branch list once per query, never per row;
  the speed test reads at 20,000 rows in milliseconds.

Tested
Per-role read tests in file 90 section F and G, separation tests in file 10,
signed-out visitors read nothing.

Can it be undone?
Yes (policies can be changed by a migration).

Recommendation
Approve.
```

```
TC-P2M1-03  ·  Phase 2 permission keys
Phase list item: Phase 2, section 12
Area: Permissions

What changes
Ten keys (DL-201, DL-212). Built-in roles get: work own leads (OW, BM, RC); import
and assign leads (OW, BM); recurring plans (OW, BM, RC); Pay Later limits
(OW, BM); approve and settle driver payouts (OW, BM, CA); reconciliation
upload (OW, BM, CA); view reports (OW, BM); view money reports (OW, BM, CA).
Manage payment profiles and export data are given to no built-in role; the Owner can give them to a custom role. Write off Pay Later,
the leaver incentive override and the Owner full download are not keys at
all: only the Owner, never given away (sections 7.2 and 9.2).

What could go wrong
- A role gets money powers the document does not give it.
How we guard against it
- The permission table test lists every key for every built-in role; existing
  companies were brought up to the same table.

Tested
File 20 permission matrix (12 new rows) and the new-company test in file 90.

Can it be undone?
Yes (role rights are data).

Recommendation
Approve.
```

```
TC-P2M1-04  ·  Wallets and Pay Later
Phase list item: Phase 2 Tier C items 3 and 4, section 7
Area: Money

What changes
One wallet per customer. Its Pay Later balance moves only with a wallet entry
(charge, settlement, cancel reversal, write-off, correction), in the same
save, with the wallet locked (DL-205).

What could go wrong
- A balance is typed, goes below zero, or no longer equals its entries.
- A charge goes past the limit, or is made with Pay Later switched off.
- An entry points at another customer's job, another job's payment, or the
  wrong kind of payment.
How we guard against it
- The database refuses a typed balance, a balance below zero, a charge with
  Pay Later off, a charge above the limit without a manager's reason, a
  write-off or correction without a reason, a job of another customer, a
  payment of another company, customer or bill, a charge that is not the
  final payment taken in the Pay Later mode for the same amount, a settlement
  that is not a Pay Later settlement payment for the same amount, and the
  same payment used twice. Entries are never changed or deleted.

Tested
File 90 section C (every refusal, including the reviewer's probe of another
customer's job with an advance payment; balance equals the sum of entries), append-
only checks in file 00, 20,000 entries in the speed test.

Can it be undone?
Yes before real data. Afterwards entries are only added to.

Recommendation
Approve.
```

```
TC-P2M1-05  ·  Recurring order rules
Phase list item: Phase 2 Tier C item 2, sections 5.3 to 5.5
Area: Jobs, recurring orders

What changes
Plans with an end date and a longest length set by the company (12 months by
default). Jobs made from a plan carry the plan and plan date (DL-206).

What could go wrong
- A plan never ends, or a job is made before the customer confirmed.
- Two jobs are made for the same plan date.
How we guard against it
- The database refuses a plan without an end date or longer than allowed, a
  plan job before the plan is confirmed and active, for another customer,
  workspace or branch, outside the plan dates, or twice for one date. The link
  never changes; ended plans never change; plans are never deleted.

Tested
File 90 section B, 5,000 plans in the speed test.

Can it be undone?
Yes (rules are migrations).

Recommendation
Approve.
```

```
TC-P2M1-06  ·  Driver payment profiles and payout lines
Phase list item: Phase 2 Tier C items 5 and 6, section 8
Area: Money, driver pay

What changes
Payment profiles with their rules, driver assignments and one payout line per
trip (otherwise per job), with the calculation kept (DL-207).

What could go wrong
- A non-driver is paid as a driver, or a driver is paid twice for a trip.
- A settled payout changes, or a line is made already approved.
- The desk reads a staff driver's pay.
How we guard against it
- Only a driver-role staff member or an external driver can be on a profile
  or a payout line; one active profile each. A new line starts Calculated.
  The dispatching desk reads only external drivers' lines (section 8.3);
  staff drivers' pay is read only by the driver and OW, BM, CA (section 8.1). One payout line per trip or job. Status moves only
  forward; amounts change only while Calculated; settled lines are frozen;
  nothing is deleted.

Tested
File 90 section D, 20,000 payout lines in the speed test.

Can it be undone?
Yes before real data.

Recommendation
Approve.
```

```
TC-P2M1-07  ·  Downloads and reconciliation records
Phase list item: Phase 2 Tier C item 8, sections 11.2, 11.4, 11.7
Area: Exports, insights

What changes
Every download is a record seen only by the person who asked; reconciliation
runs and rows are kept (DL-209).

What could go wrong
- A download link lives too long, or another person sees someone's download.
- A reconciliation run is changed after the fact.
How we guard against it
- Status moves Queued, Preparing, Ready or Failed, then Expired; a ready link
  is valid at most 24 hours; the Owner full download is always a zip; what was
  asked never changes; nothing is deleted. Reconciliation runs and rows never
  change.

Tested
File 90 section E and read tests in section F.

Can it be undone?
Yes before real data.

Recommendation
Approve.
```

```
TC-P2M1-08  ·  Incentive disputes and the leaver override
Phase list item: Phase 2 Tier C item 7, sections 9.1 and 9.2
Area: Earnings

What changes
Two tables next to the Phase 1 earnings tables: a dispute of one incentive
line with its decision (keep, change with a reason, reject), and the Owner's
one-time override to keep paying a recurring incentive after the signer left
(DL-210). The "disputed" line status and the "recurring" rule kind are added
by step 7 with its actions.

What could go wrong
- A disputed line is settled before the dispute is decided.
- A decision is changed afterwards, or a dispute is raised for someone else.
- An override pays past the plan's end.
How we guard against it
- A line with an open dispute cannot be settled; filing a dispute locks the
  line, so a dispute and a settle at the same moment never both go through;
  one open dispute per line;
  a dispute is for the line's own person, branch and amount, and only while
  the line is pending or approved; a decided dispute never changes; a change
  needs a new amount and a reason. One override per plan, for its own signer,
  never past the plan's end date, never changed or deleted.

Tested
File 90 section G (14 dispute and 5 override rules, 5 read checks), four
two-connection race checks in scripts/db-race-test.mjs (dispute while settling
and settle while disputing), separation and append-only checks.

Can it be undone?
Yes before real data.

Recommendation
Approve.
```
