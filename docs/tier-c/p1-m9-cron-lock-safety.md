# P1-M9 Tier C review card: background runs never deadlock with a person's save

Pull request: see the PR that adds this file. Decisions DL-1300 to DL-1306.

```
TC-P1M9-60  ·  Every-minute runs cannot deadlock with a person's save
Phase list item: Pending lead auto-cancel and reminders (Phase 1), delay alerts (Phase 2)
Area: Database functions (background runs), database tests

What changes
Three background runs work every minute: cancelling old pending leads,
reminding staff about pending leads, and delay alerts. Until now the first two
put a strong hold on a job while they worked. If a person's save was holding
something the run needed, and that save then tried to add a record to the same
job, both waited for each other and the database stopped one of them. This is
the error that sometimes failed our test checks.
Now a run puts a lighter hold on a job, one that never stops a person adding
records to it, and works one job at a time with a short wait (a fifth of a
second). If anything it needs is busy, it leaves that job and does it a minute
later. What gets cancelled, reminded and alerted is the same as before.

What could go wrong
- A busy job is cancelled, reminded or alerted one minute later than before.
  It is never skipped for good and never done twice (checked by tests).
- In one rare case a person's save can still be stopped: a long run that has
  just handled a lead, and a person who is holding a staff record and then opens
  that same lead. This was possible before too and is much rarer now.
- No money, permission, tenant separation or screen is changed. No test was
  removed or loosened; 13 new checks and 10 new two-connection race checks
  were added. The race check reproduces the old deadlock on the old code.

Recommendation: Approve
Decision: Pending
```
