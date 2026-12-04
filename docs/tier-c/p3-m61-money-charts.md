# Tier C review card: pictures on the money overview

From the full prototype layout match, part C (Ibrahim chose the full match). Decisions: DL-2160 to DL-2166. Files: `src/modules/money/charts.ts`, `src/modules/money/server/charts.ts`, `src/modules/money/server/data.ts`, `src/modules/money/components/MoneyCharts.tsx`, `src/modules/money/components/CashOverviewScreen.tsx`, `src/modules/money/components/money.css`, `src/app/(staff)/money/actions.ts`, `src/app/(staff)/money/cash/page.tsx`, the money language file and tests.

```
TC-P3M61-01  ·  Daily money chart and "how customers paid" ring on the cash overview
Phase list item: interface (approved prototype layout), read only
Area: money module screens (cash overview)

What changes
The cash overview gains two pictures, as in the prototype: money
recorded each day for the last 14 days (cash at the base, other ways
on top) and a ring showing how customers paid, by payment mode, with
amounts and shares. They are drawn from payments already recorded.
Nothing is stored, changed or removed, and no permission changes.

What could go wrong
- Someone sees money from a branch they could not see before.
- The pictures add up differently from the statement.
- The page scrolls sideways or moves for someone who asked for less
  motion.
How we guard against it
- Every row is read as the signed-in person under the payments
  table's own rules, then narrowed to the overview's own branches.
  The page still needs "View all cash"; the reload checks it again on
  the server. No database change, no server key. Tested.
- Refunds and corrections are taken off the same way the statement
  takes them off. Tested with refunds, month ends and empty days.
- Checked for sideways scroll at every 10px from 320 to 1920px; the
  reduced-motion rule keeps the pictures still.

Can it be undone?
Yes: remove the pictures from the overview. No data is involved.

Recommendation
Approve. Read only, same people, same figures; it is the prototype
Ibrahim chose.
```
