# Tier C review card: a package sold by mistake (P22-M13)

Decision: DL-6040. Migration: 20270110000100_membership_cancel_sale.sql (new entries and one new column; nothing that exists is changed). A new migration can take the step out again.
Tests: 97_memberships.test.sql, section "a sale cancelled"; src/modules/memberships.

```
TC-P22M13-06  ·  The Owner can cancel a package that was sold by mistake
Area: Money

What changes
- On the customer's page the Owner sees "Cancel this sale" next to a package
  of which nothing is used yet. A reason is needed.
- The whole amount is recorded as given back today, or the next day if today
  is already closed there, in the way it was paid. Cash given back comes off that location's desk cash.
- The package and its prepaid balance stop at once. The customer's page keeps
  it as "Sale cancelled", with the date and the reason.

What could go wrong
- The money is recorded as given back, but nobody gives it back. HomeDesk
  moves no money: the person who cancels does that by hand.
- Something of the package is already used.
How we guard against it
- The page says so before the press. As soon as one visit or one rupee is
  used, the sale cannot be cancelled until that is given back first.
- Nothing is edited or deleted: the first payment stays, and the correction
  stands beside it, once, for the whole amount.

Not touched: packages that are used or ended, orders, points,
earnings, other companies.

Recommendation: Approve
```
