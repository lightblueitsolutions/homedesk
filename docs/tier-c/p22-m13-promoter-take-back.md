# Tier C review card: promoter pay for a sale that was cut to zero (P22-M13)

Decision: DL-6041. Migration: 20270110000200_promoter_take_back.sql (two new columns and new lines; no line that exists is changed). A new migration can take the step out again.
Tests: 98_referrals.test.sql, section "promoter pay already paid"; src/modules/referrals.

```
TC-P22M13-07  ·  Promoter pay already paid comes off the next payment
Area: Money

What changes
- A promoter was paid for a new customer, and later that sale is cut to zero:
  the amount is taken off the promoter's next payment.
- A payment is never below zero. What does not fit waits for the one after.
- When the sale is put right again, what still waited is dropped, and what was
  already taken is paid with the next payment.
- The Promoter pay page lists what is still to come off, and says before the
  press what is paid and what is taken off. A staff promoter sees it too.

What could go wrong
- A promoter who brings nobody any more has no next payment, so the amount
  stays open. HomeDesk asks nobody to pay in.
- The amount changes while somebody is about to pay.
- A sale that was cut to zero before this change is not looked at again.
- Pay that was not paid yet when the sale was cut stays rejected, as today, also
  when the sale is put right again. A referral's points stay taken back too.
How we guard against it
- The open amount stays on the page until it is taken off.
- When the figure changed, nothing is marked paid and the new one is shown.
- The paid line stays as it was. The new line stands beside it, once, and is
  never larger than what was paid.

Not touched: points, vouchers, other staff incentives, other companies.

Recommendation: Approve
```
