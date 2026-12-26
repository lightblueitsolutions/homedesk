# Tier C review card: a Pay Later order counts once in the Money overview pictures

Found in a review on 26 Dec 2026. Decision DL-5245. Display only: no
database change and no stored amount changes.

```
TC-P22M4-09  ·  Money overview: a Pay Later order counts once
Phase list item: Money figures on screen, Tier C (money)
Area: src/modules/money/charts.ts, src/modules/money/server/charts.ts

What changes
An order put on Pay Later was counted twice in the two pictures: when
it was put on Pay Later, and again when the customer paid. The figure
was too high. It now counts once, on the day the money comes in.
Points and prepaid balance used on an order are left out the same way.

What could go wrong
- Real money is left out of the pictures.
How we guard against it
- Only the three built-in modes that bring no money in are left out.
  Every other mode counts as before. Tested.
- The statement, cash in hand and end-of-day figures are not touched.

Can it be undone?
Yes, by a later change. No data is involved.

Recommendation
Approve.
```
