# P1-M9 Tier C review card: demo seed uses the company's date

Decision DL-1307. Test data only.

```
TC-P1M9-61  ·  Demo seed dates follow the company's day, not the server's
Phase list item: Seed data (Build Brief section 5)
Area: Seed script (demo data), database tests

What changes
Two demo jobs and a few demo incentive lines are dated "today" when the demo
data is loaded. They used the server's date, which runs on UK time; Demo
Healthcare works on India time. Every evening after midnight in India the
checks saw "today's" demo job as yesterday's and failed. They now use the
company's own date, like the rest of the product.

What could go wrong
- Nothing in the app, money, permissions or tenant separation changes. No
  check was removed or loosened.
- The demo data already on the sandbox is not touched (the seed only adds
  rows that are missing).

Recommendation: Approve
Decision: Pending
```
