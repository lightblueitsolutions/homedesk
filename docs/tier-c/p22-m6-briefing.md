# Tier C review card: Morning briefing

Phase 2 section 11.6 and milestone M6. Decisions: DL-6010 to DL-6013. Migration: 20270102000100_m6_briefing.sql. Tests: 99_m6_briefing.test.sql, src/modules/briefing, tests/acceptance/briefing.spec.ts.

```
TC-P22M6-02  ·  Morning briefing
Area: tenant_settings (two new columns), app.briefing_days (new),
      public.morning_briefing, public.briefing_action,
      app.run_every_minute, app.push_events, two new reports,
      /briefing, Today, Settings > Notifications

What changes
At 8:00 AM the Super Admin (whole company) and each branch manager
(own locations) get one alert: days not closed first, then
yesterday's orders and today's planned ones. It opens a page with
each location's orders, billed, received, cash still held and by
whom, open complaints and follow-ups. Every number opens its list.
The Super Admin can change the time or switch it off.

What could go wrong
- Someone gets the briefing twice, or in the middle of the day.
- A manager sees a location, or money, that is not theirs to see.
- A customer, an amount or a staff name shows on a locked phone.
- A number on the page differs from the list it opens.
- One company's failure stops the briefing of the others.
How we guard against it
- One row for each company and day is written before sending. Running
  twice, late, and in another time zone are tested.
- The database leaves out every line whose list the person may not
  open there, also when an area is switched off for one location.
  Two companies tested.
- The alert holds only counts, the date and location names. Tested.
- Both come from the same figures; a test compares every number with
  its list on eight days, for two roles.
- Each company is sent on its own; a failure is noted and tried again
  the next minute.

Can it be undone?
Yes. The Super Admin switches it off; nothing else changes.

Recommendation
Approve.
```
