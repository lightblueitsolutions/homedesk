# Tier C review card: a paused recurring order does not come back to its old dates (P22-M13)

Decision: DL-6045. Migration: 20270109030000_recurring_no_date_twice.sql (one function; no row changes). A new migration can put the old text back.
Tests: 99_m13_recurring_paused.test.sql.

```
TC-P22M13-13  ·  A paused recurring order does not come back to its old dates
Area: Recurring orders

What changes
- After the last date of a recurring order, HomeDesk does not look again
  at the dates for which it was paused. Before, those could become an
  order that nobody wanted, or a task about a missed date.

What could go wrong
- A date that should be made is left out.
How we guard against it
- Every plan with a next date works as before; all tests of recurring
  orders pass unchanged.

Not touched: orders and tasks that exist, pausing and resuming itself.

Recommendation: Approve
```
