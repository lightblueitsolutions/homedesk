# Tier C review card: every-minute run skips minutes with nothing due (standard 6.1 §13.3 A24, B9, C7)

Decisions: DL-3600 to DL-3605. Migration: 20261212600000_std13_every_minute_early_exit.sql. Tests: 99_every_minute_early_exit (16 tests, including a four-day, minute-grid proof that no alert or pending lead falls due before the remembered moment), plus the unchanged 95_delay_alerts, 86_pending_reminders, 75_jobs, 99_auto_close_demo and 99_cron_lock_safety files.

```
TC-P10M13-01  ·  Every-minute run: early exit when nothing can be due
Standard: 6.1 §13.3 A24, B9, C7 (scheduled jobs 10% or less of database time)
Area: app.run_every_minute, new app.every_minute_state (one row), three
      "next possible moment" functions, one index on jobs.updated_at,
      two partial indexes, one trigger on branch holiday removal

What changes
The every-minute run (delay alerts, pending lead cancel and reminders,
day-end close) used about 80% of all database time on the sandbox while
finding nothing to do on almost every minute. Now each part remembers
the earliest moment it could next have work and only runs in full then,
or when an order, workspace, stage, company or branch setting, opening
hour or holiday changed, or 30 minutes passed. Quiet minutes cost one
small read (about 4 ms instead of 25 ms locally, about 95 ms hosted).

What could go wrong
- An alert or reminder goes out later than before because the
  remembered moment was wrong.
How we guard against it
- The moment is worked out from the same rules as the alert itself,
  and can only be earlier than the real one (open time grows at most one
  second a second). A test walks four days of minutes over two companies
  with different opening hours and finds no case where something fell
  due before the remembered moment. A change to any record the run reads
  makes the next minute run in full, and every 30 minutes it runs in
  full anyway. The alert, reminder and close functions are unchanged.

Can it be undone?
Yes: one migration puts the old run back; no data changes.

Recommendation
Approve.
```
