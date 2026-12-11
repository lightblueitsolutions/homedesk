# P9-M31 Tier C review card: one every-minute database run (slow-clicks audit step 9)

Decision: DL-2832. Migration: 20261211400000_speed_every_minute_run.sql.

```
TC-P9M31-01  ·  The three every-minute runs become one job that skips idle minutes
Area: Database background runs (pending leads, delay alerts)

What changes
One pg_cron job, homedesk-every-minute, replaces three. It runs the
pending-lead auto-cancel and reminders only when an uncancelled pending
lead exists, and delay alerts only when an open order exists. The three
run functions are not changed.

What could go wrong
- A pending lead is not cancelled at the daily time, or not reminded.
- A delay alert is missed.
- One run failing stops the others.
- Someone signed in starts the run.
How we guard against it
- The skip checks are exactly the conditions the runs themselves need:
  no pending lead means nothing to cancel or remind; no open order means
  nothing can be late.
- Each run is in its own protected step; a failure is logged and the next
  run still goes.
- Signed-in people and visitors have no right to call it (tested).
- Tests check the one job exists, the old three are gone, it calls each
  run, and it still cancels a pending lead at the daily moment.

Tested
75_jobs, 86_pending_reminders, 95_delay_alerts, 99_cron_lock_safety.

Can it be undone?
Yes. A later migration can schedule the three jobs again.

Recommendation
Approve.
```
