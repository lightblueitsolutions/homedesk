# Tier C review cards: Incentive calculator (Ibrahim's request, 23 Nov 2026)

Cards from the incentive calculator thread. Decisions: DL-1100 to DL-1110. Tests: 53 database tests (99_incentive_calculator: who sees which plans by role, branch, dates and the paused switch; the Owner's preview without anyone's numbers; refusals; two companies; the month's arithmetic for flat, percent, tiers by jobs and tiers by sales; the preview equals what the real run paid for 12 jobs, for tiers by jobs and by sales; a preview writes nothing; the company switch, its log and who may change it; the recent average counts only the plan's own branches; no calculator without "View own incentives"), and 11 unit and screen tests. Updated after the independent review (B1 migration renamed to 20261129100000, S1 to S3, N1, N2). Checked in a browser at 320, 390, 1024 and 1440 px wide: no sideways scrolling.

```
TC-P3M12-01  ·  Incentive calculator reads (preview of a month's incentive)
Phase list item: Ibrahim's request, 23 Nov 2026 (incentive calculator)
Area: Money (incentives, read only), permissions

What changes
Two new database reads for signed-in staff:
- the calculator's choices: the departments and incentive plans that
  cover the person now (active, today between the plan's dates, their
  role, one of their branches), with their own jobs this month and
  their own recent average sale;
- one plan's month: what the 1st, 2nd, ... nth job of a month would
  pay and the running total, worked out with the SAME arithmetic the
  real incentive run uses, job by job.
Nothing is recorded and nothing changes.

What could go wrong
- A person sees another person's plan, jobs or average sale.
- A person sees another company's plans.
- The preview shows more (or less) than the real run would pay, and
  staff feel misled.
- The read is used to change data.
How we guard against it
- The database picks the plans from the signed-in person's own role
  and branches; asking for any other plan id is refused. Their jobs
  and average are their own only. Tested.
- Every lookup is inside the person's own company; another company's
  Owner and field staff get nothing, even by plan id. Tested.
- The month calls the real run's own arithmetic. A test does 12 real
  jobs and checks the real lines add up to the preview, for levels by
  jobs and by sales. The screen says "Preview only, actual pay
  depends on approved sales" and states its two assumptions (same
  sale per job, job done alone).
- Both reads are marked read-only to the database; a test checks a
  preview writes no line and no log row.

Can it be undone?
Yes. It only reads. Switching the calculator off hides it.

Recommendation
Approve.
```

```
TC-P3M12-02  ·  Owner preview of any current plan
Phase list item: Ibrahim's request, 23 Nov 2026
Area: Permissions, money (read only)

What changes
Someone with "Manage incentive rules" (the Owner) can open the
calculator for every current plan, to see what staff see. For a plan
that does not cover the Owner, no person's numbers are shown (no jobs
this month, no average sale).

What could go wrong
- The Owner's view leaks a staff member's numbers.
How we guard against it
- The Owner's preview of a plan not their own has no person's data at
  all; tested. The Owner can already see and edit every plan.

Can it be undone?
Yes. Read only.

Recommendation
Approve.
```

```
TC-P3M12-03  ·  Company switch "Staff can use the incentive calculator"
Phase list item: Ibrahim's request, 23 Nov 2026 (tenant on/off)
Area: Database schema (one new company setting), permissions

What changes
A new company setting, on by default. Off: staff cannot open the
calculator and its link is hidden; the Owner still can, with a note
that staff cannot. Changed only by the Owner on Settings, through the
server-only door, which records who, when and from where.

What could go wrong
- Someone other than the Owner switches it.
- Switching it in one company changes another.
How we guard against it
- Only the Owner may change it (DL-1110): a branch manager, and even
  a copied role given "Manage incentive rules", is refused; signed-in
  users cannot call the door directly. Tested.
- The change is for the Owner's own company only; the other company's
  switch is untouched. Tested. The change is in the activity log.

Can it be undone?
Yes. Switch it back.

Recommendation
Approve.
```

```
TC-P3M12-04  ·  Migration 20261129100000_p3_incentive_calculator
Phase list item: Ibrahim's request, 23 Nov 2026
Area: Database schema

What changes
Adds one column to the company settings (on by default) and the read
functions and door above. No table is created, no row is changed, no
existing function is changed.

What could go wrong
- The migration fails on the live sandbox or changes existing data.
How we guard against it
- It only adds; it runs from zero with every other migration in the
  database gate, and the whole database suite runs on it.

Can it be undone?
Yes. The column and functions can be dropped by a later migration;
nothing else depends on them.

Recommendation
Approve.
```
