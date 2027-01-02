# Tier C review card: a direct request is refused like the page (P22-M13)

Decision: DL-6050. Migration: 20270110000300_direct_requests_follow_the_pages.sql (one guard, one read rule made stricter, fewer columns open to read). No row changes. A new migration can put the old rules back.
Tests: 99_m13_direct_requests.test.sql (15).

```
TC-P22M13-32  ·  A direct request is refused like the page
Area: Permissions

What changes
- Only the Super Admin changes at which locations a person in a
  manager-level or higher role works, whichever way the request comes.
  Nobody changes their own.
- The list of vouchers is read only by people who may open the vouchers or
  the referrals page. The shared code, the budget and the named customers
  come only from the vouchers page.

What could go wrong
- A page that reads one of these lists shows less than before.
How we guard against it
- The staff page, the vouchers page and the referrals page were tested with
  the new rules; they show what they showed.

Not touched: who may manage staff or vouchers, and giving a voucher to an
order.

Recommendation: Approve
```
