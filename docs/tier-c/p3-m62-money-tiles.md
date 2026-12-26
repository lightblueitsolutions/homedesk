# Tier C review card: number tiles on the money overview

From the full prototype layout match (Ibrahim chose the full match). Decisions: DL-2180 to DL-2185, DL-5245 and DL-5250. Files: `src/modules/money/tiles.ts`, `src/modules/money/charts.ts`, `src/modules/money/server/charts.ts`, `src/modules/money/server/data.ts`, `src/modules/money/components/MoneyTiles.tsx`, `src/modules/money/components/CashOverviewScreen.tsx`, `src/modules/money/components/money.css`, `src/app/(staff)/money/cash/page.tsx`, the money language file and tests.

```
TC-P3M62-01  ·  Four number tiles on the cash overview
Phase list item: interface (approved prototype layout), read only
Area: money module screens (cash overview)

What changes
The cash overview opens with the prototype's four tiles: money
recorded this month (against last month to the same day), money taken
on delivery (with its share of orders), the open Pay Later balance
(with how many customers owe) and advances taken (with how many
orders). They come from payments and Pay Later records that already
exist. Nothing is stored, changed or removed, and no permission
changes.

What could go wrong
- Someone sees money they could not see before.
- A tile adds up differently from the statement or the Pay Later list.
- The page scrolls sideways or moves for someone who asked for less
  motion.
How we guard against it
- Payment rows are read as the signed-in person under the table's
  own rules and narrowed to the overview's branches, as for the
  charts already approved (TC-P3M61-01). Pay Later totals come from
  the Pay Later list's own read, which already allows "View all
  cash"; only totals reach the screen. No database change, no server
  key. Tested.
- Only money that came in counts: an order put on Pay Later, or paid
  with points or a prepaid balance, is not counted as money taken.
  The Pay Later money counts on the day it is paid. The two pictures
  below follow the same rule. Tips are shown on their own line, not
  inside the total; the pictures say that they include them. Tested
  (DL-5245, DL-5250).
- Refunds and corrections count the way the statement counts them,
  and a correction of an old tip or advance stays with its kind;
  month ends and short months are tested.
- Checked for sideways scroll at every 10px from 320 to 1920px; the
  reduced-motion rule keeps the tiles still.

Can it be undone?
Yes: remove the tiles. No data is involved.

Recommendation
Approve. Read only, same people, same figures; it is the prototype
Ibrahim chose.
```
