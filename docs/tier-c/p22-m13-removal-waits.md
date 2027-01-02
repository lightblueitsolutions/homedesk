# Tier C review card: removing personal details waits for open work (P22-M13)

Decision: DL-6048. Migration: 20270109060000_removal_waits_for_open_work.sql (one check inside the removal, one list for the page, one guard on new orders and one on new leads). No row changes. Can be put back.
Tests: 99_m13_removal_waits.test.sql (31), race 50 in db-race-test.mjs (an order saved at the same moment), screens.test.tsx of customers. Nine older tests end the open orders first, because their subject is what the removal takes away.

```
TC-P22M13-16  ·  Removing personal details waits for open work
Area: Personal data

What changes
- "Remove personal details" is refused while the customer has an order that
  is not completed or cancelled, or a lead that is still open.
- The page names each one, with a link, so that it can be finished or
  cancelled first. Work at a location that the person may not open is only
  counted; the Super Admin sees all of it.

What could go wrong
- An order is saved at the very moment that the details are removed.
- A lead cannot be closed because leads are switched off.
How we guard against it
- One waits for the other: either the order is there and the removal is
  refused, or the details are gone and the order is refused.
- While leads are switched off a lead does not count. The removal ends it.

Not touched: who may remove details, what is removed, payments, and orders
that are completed and still to be paid.

Recommendation: Approve
```
