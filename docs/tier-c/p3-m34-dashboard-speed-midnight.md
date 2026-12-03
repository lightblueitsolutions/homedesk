# Tier C review card: Dashboard speed test stays correct just after midnight

Test-only fix. No product code, migration, table or function changes. The pull request touches only a database test file (`supabase/tests/database/93_dashboard_speed.test.sql`, `supabase/tests/database/89_today_speed.test.sql` and `supabase/tests/database/88_today.test.sql`, the same kind of fixture line in each), which the merge gate treats as Tier C because it sits under `supabase/`. Decision: DL-1830.

```
TC-P3M34-01  ·  Dashboard speed test stays correct just after midnight
Phase list item: none (test fixture only); card needed only because supabase/ changes
Area: Database tests 93_dashboard_speed and 89_today_speed (test 4 in each) and 88_today (tests 15, 29 to 33, 59, 60): today's completed and cancelled jobs

What changes
The speed tests create 100 jobs "completed today", finished between 1
and 400 seconds before now; 88_today has one job completed 5 minutes ago
and one cancelled 1 minute ago. If the checks run in the first few minutes
after midnight India time, some of those jobs land on yesterday and
the dashboard rightly does not count them: the test failed although
the product was right. Now each completion time is never earlier than
the start of today in India time.

What could go wrong
- The test could become easier to pass and hide a real fault.
How we guard against it
- The assertions, row counts and speed limits are unchanged, and the
  product's dashboard code is untouched. The jobs are now guaranteed
  to be today's, so the test checks what it always meant to check.

Can it be undone?
Yes: a test file only.

Recommendation
Approve.
```
