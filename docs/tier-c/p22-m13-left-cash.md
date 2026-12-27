# Tier C review card: cash that somebody still held when they left (P22-M13)

Decision: DL-6049. Migration: 20270109070000_cash_of_staff_who_left.sql (one column "received without a code" that is off for every handover until now, one new action, four lists that show it). No amount changes. The action can be taken out again; handovers recorded with it stay.
Tests: 99_m13_left_cash.test.sql (37), race 51 in db-race-test.mjs (two managers at the same moment), screens.test.tsx and saves.test.ts of money.

```
TC-P22M13-17  ·  Cash of staff who left
Area: Money

What changes
- When somebody's account is deactivated and they still hold cash, a Branch
  Manager or the Super Admin with the right to receive cash can take it in
  without that person's code.
- It needs a reason. What was counted and what was expected are both kept.
- When all locations of that person are closed, the Super Admin takes it in
  at any other location.
- The activity log, the Cash overview and the desk statement say that no code
  was used.

What could go wrong
- Somebody takes in less than there was, and nobody notices.
- It is used for a person who still works here, to go round the code.
How we guard against it
- What is missing stays open under the name of the person who left, and is
  shown next to the amount.
- It is refused while the account is active, locked or suspended.
- Two managers at the same moment cannot take in the same cash twice.

Not touched: handovers with a code, outside drivers, who may receive cash,
and reversing a wrong handover.

Recommendation: Approve
```
