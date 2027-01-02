# Tier C review card: an invoice number and points are counted once (P22-M13)

Decision: DL-6051. Migration: 20270110000400_points_and_bill_numbers_count_once.sql (four functions and a small helper; no row changes). A new migration can put the old text back.
Tests: 99_m13_count_once.test.sql (17).

```
TC-P22M13-33  ·  An invoice number and points are counted once
Area: Money

What changes
- An invoice number that already stands on an order is refused a second
  time. The page says to correct that line instead.
- The month-end statement counts as "paid with points" only what customers
  paid with points, not an advance that was kept as points.

What could go wrong
- Somebody splits one invoice over two lines of the same order.
How we guard against it
- The amount of the line can be corrected up or down, with a reason. The
  same number on another order still works.

Not touched: lines that exist, amounts, totals of any order.

Recommendation: Approve
```
