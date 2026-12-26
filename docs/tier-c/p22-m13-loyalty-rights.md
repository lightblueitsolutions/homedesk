# Tier C review cards: points, prepaid balance, free delivery and offers settings (P22-M13)

Decision: DL-6220. Migration: 20270101905000_loyalty_reads_ask_for_the_right.sql (seven checks and lists answer in a stricter way; no row changes). A new migration can put the old text back.
Tests: 99_loyalty_rights.test.sql, 98_delivery_offers.test.sql.

```
TC-P22M13-01  ·  A customer's prepaid balance opens only with the right to it
Area: Permissions

What changes
A customer's points and prepaid balance, and the link that shows them to
the customer, open only for people whose role gives the right to them.
A right that a role does not have always counts as "no".

What could go wrong
- Somebody who needs it no longer sees it.
How we guard against it
- The roles that a company starts with are tested: Super Admin, Branch
  Manager and Receptionist keep both, and the Receptionist still makes the
  link. Field staff see neither, as before.
- Each right is tested alone, and a role without any right.

Not touched: amounts, points, payments, any stored record.

Recommendation: Approve
```

```
TC-P22M13-02  ·  Three more lists ask for the right first
Area: Permissions

What changes
- A customer's free delivery: for who may see all customers or give free
  delivery.
- The points, vouchers and memberships on an order: for who may see orders,
  and for who does that order.
- The offers settings: for who may open their screen in Settings.

What could go wrong
- A role that a company made itself, and that relied on one of these
  without the right, needs the right added.
How we guard against it
- For each of the six roles that a company starts with, every list is read
  for every customer and order as it was before and as it is now: whatever
  that person can open shows the same.
- Limits by location stay as they are (DL-5244).

Not touched: amounts, screens, any stored record.

Recommendation: Approve
```
