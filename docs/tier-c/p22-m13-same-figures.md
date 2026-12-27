# Tier C review card: the same figure on every page (P22-M13)

Decision: DL-6044. Migration: 20270109020000_same_figure_everywhere.sql (four functions that read; no row changes). A new migration can put the old text back.
Tests: 99_m13_same_figures.test.sql, 99_m3_pay_later_speed.test.sql.

```
TC-P22M13-12  ·  The same figure on every page
Area: Money

What changes
- Balance due counts an unpaid order at its own location only, also when
  the customer paid Pay Later at another one.
- The dashboard and the Pay Later report show the same oldest unpaid day
  as the Pay Later list.
- A customer's Pay Later page lists Pay Later only, not prepaid money.
- When one order of a trip is cancelled and its advance becomes points,
  the other order earns points on its own amount only.

What could go wrong
- A page becomes slow for a company with many customers.
How we guard against it
- 5,000 customers with Pay Later are answered in under half a second.

Not touched: any amount that is stored, points that were earned before.

Recommendation: Approve
```
