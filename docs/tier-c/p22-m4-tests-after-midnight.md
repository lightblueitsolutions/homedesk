# P22-M4 Tier C review card: three tests at midnight

Tests only: 88_today.test.sql, 97_vouchers.test.sql, 99_board_delivered.test.sql. No product file and no database change.

```
TC-P22M4-20  ·  Three tests no longer fail around midnight
Area: automatic checks

What was wrong
- One test makes an order "delivered 5 minutes ago" and expects it under
  today. From 00:00 to 00:05 in India, 5 minutes ago was yesterday.
- One test makes a flash sale that ended one minute ago. In the first
  minute of the day no sale can have ended today.
- One test expects two example orders under today. When a run loads
  them before midnight and reads them after it, they are yesterday's.
HomeDesk itself answered correctly each time.

What changes
- The order is delivered 5 minutes ago, but never before midnight.
- In the first minute of the day the sale starts in one minute instead.
- The two example orders are set to today at the start of that test.
Every check stays, with the same expected answer.

Proof
The first test failed at 00:01 on 27 December and passed at 00:02 with
the repair, within the same five minutes. The third failed at 00:01 in a
run that began at 23:55. With the example orders set to yesterday by hand
it fails in the same way, and passes with the repair.
```
