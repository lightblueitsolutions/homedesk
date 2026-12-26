# Tier C review card: Bill matching

Phase 2 section 11.4 and milestone M6. Decisions: DL-6000 to DL-6004. Migrations: 20261230900000_m6_bill_matching.sql, 20270102000200_m6_matching_file.sql. Tests: 99_m6_matching.test.sql, 99_m6_matching_file.test.sql, 99_m6_matching_speed.test.sql, tests/acceptance/matching.spec.ts.

```
TC-P22M6-01  ·  Bill matching
Area: reconciliation_uploads, reconciliation_rows (both empty until
      now), public.reconciliation_action, reconciliation_places,
      reconciliation_history, reconciliation_may_download, Money > Match bills

What changes
People with "Upload bills for matching" (Super Admin, Branch Manager
and Cashier by default) choose a location, dates and the bill list of
the billing software. HomeDesk shows which bills match, where the
amount differs, what is only on one side, what is repeated in the file
and what could not be read, each with its count, total and orders.
The result is kept with its date and who made it.
People who also have "Download all reports" (Super Admin by default)
can download a result as PDF, Excel or CSV.

What could go wrong
- Matching changes a bill or an order.
- Someone sees the bills of a location that is not theirs.
- A Cashier who may not open money reports sees the bill amounts of
  their location for the dates they choose.
- A result leaves the product in a file.
- A wrong column or an unclear amount gives a wrong result.
- A large file slows the product down.
How we guard against it
- The save writes only its own two tables. A test compares every table
  before and after. Tested.
- The database checks the right and the location on every save and
  read, also for old results. Two companies tested.
- That amount is what matching is for. The right can be taken away
  from a role under Settings, Roles, and stops at once.
- A download needs both rights at that location, checked again in the
  database, and each one is in the activity log. Tested.
- The first lines and the total are shown before matching; what is
  unclear is listed as unreadable, never guessed.
- At most 20,000 lines; that size is tested against 20,000 bills.

Can it be undone?
Yes. Take the right away from the roles; saved results stay and touch
nothing.

Recommendation
Approve.
```
