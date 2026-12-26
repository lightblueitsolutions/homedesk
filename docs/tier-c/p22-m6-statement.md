# Tier C review card: Month-end statement

Phase 2 section 11.5 and milestone M6. Decisions: DL-6020 to DL-6023. Migration: 20270102000300_m6_month_statement.sql. Tests: 99_m6_statement.test.sql, src/modules/month-statement, tests/acceptance/month-statement.spec.ts.

```
TC-P22M6-03  ·  Month-end statement
Area: tenant_settings (one new column), public.report_month_statement,
      public.month_statement_action, app.reports, app.report_file_rights,
      app.report_area_ids, /reports/month_statement

What changes
One page for a location and a month, also as PDF, Excel and CSV:
billed, corrections, discounts, received by payment mode, tips, cash
handed over, what is still owed, incentives, driver pay, and what is
left before rent and salaries. Days nobody closed are named on top.

What could go wrong
- A figure differs from the report or the day-end close it stands for.
- Someone reads "what is left" as profit.
- A person sees another location, or staff pay that is not theirs to see.
How we guard against it
- It reads the same figures as the reports and the day-end close; tests
  compare it with both, day by day.
- The page and the file say that it is not profit. The Super Admin can
  hide the line; then its amount is not sent at all.
- The rules of the money reports decide who opens it and for which
  location. Without the right to incentives or driver pay at every
  location shown, those lines and "what is left" are not sent. A file
  ends when its reader loses such a right.

Can it be undone?
Yes. It only reads. No order, bill or payment changes.

Recommendation
Approve.
```
