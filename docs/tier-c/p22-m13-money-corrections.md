# Tier C review card: money corrections do what they say (P22-M13)

Decision: DL-6043. Migration: 20270109010000_money_corrections_right.sql (three functions; no row changes). A new migration can put the old text back.
Tests: 99_m13_money_corrections.test.sql, scripts/db-race-test.mjs (race 49), screens.test.tsx.

```
TC-P22M13-11  ·  Money corrections do what they say
Area: Money

What changes
- A refund that was typed too high is corrected with "less", and then less
  was given back. "More" is one more refund, with the same limits,
  out of the same hands as the first one. The page says so.
- When the desk receives a driver's cash while somebody corrects that
  driver's payment, one waits for the other.
- The pay or the tip of a person who is not a driver any more can still be
  put right.

What could go wrong
- Somebody learned to use "more" for less.
How we guard against it
- The dialog says in words what each does, and the line that is added is
  named "less given back".
- Every limit is tested, also with two people at the same moment.

Not touched: lines that exist, all other corrections, incentives.

Recommendation: Approve
```
