# Tier C review card: Earnings speed test independent of the day of the month

Test-only fix. No product code, migration, table or function changes. The pull request touches only a database test file (`supabase/tests/database/89_earnings_speed.test.sql`), which the merge gate treats as Tier C because it sits under `supabase/` and checks earnings (money). Decision: DL-1810.

```
TC-P3M31-01  ·  Earnings speed test fixture independent of day of month
Phase list item: none (test fixture only); card needed only because supabase/ changes
Area: Database test 89_earnings_speed (test 4, the tiered rule)

What changes
The speed test loads 20,000 completed jobs. It used to complete one
every 14 minutes back from "now", so on the 1st to 3rd of a month too
few Injection jobs fell inside the month and the tiered rule rightly
gave the first tier: the test failed although the product was right.
Now the newest 1,200 load jobs are spread between the start of the
current month (India time) and now; the rest go back every 14 minutes
as before. The four checks, the 20,000 jobs, the lines and the half
second speed limit are unchanged.

What could go wrong
- The test could become easier to pass and hide a real fault.
How we guard against it
- The assertion is word for word the same (second tier, 9.00), and the
  product's month calculation is untouched. Run locally on 1 Dec: the
  old test fails (5.00 instead of 9.00), the new one passes.
- The month now always holds at least 1,200 jobs, never fewer than the
  old test had, so the speed checks are no lighter.

Can it be undone?
Yes: a test file only.

Recommendation
Approve.
```
