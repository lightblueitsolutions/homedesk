# P10-M94 Tier C review card: the clock's date switch (standard 6.1 section 9.4)

"P10" marks standard 6.1 work; "M94" is section 9.4. Decisions: DL-3400 to DL-3403.
Migration: 20261212400000_std61_clock_date.sql. Tests: 12 database tests in 99_std61_clock_date,
3 unit tests in src/core/shell/clock.test.tsx.

```
TC-P10M94-01  ·  "Show the date beside the clock" company setting
Phase list item: Standard 6.1 section 9.4
Area: Database (schema)

What changes
Company settings get one new switch, "Show the date beside the clock".
New companies start with it off (the standard's default). Every company
that exists today keeps the date it sees now until its Owner switches it
off. Only the Owner can change it; the change goes into the activity log.
The clock also stops using India time for every company: it now uses the
company's own time zone, 12/24-hour clock and date format.

What could go wrong
- A company loses the date it is used to without asking.
- Someone other than the Owner changes it.
- A double tap saves twice.
How we guard against it
- Existing companies are set to "on" in the same step that adds it.
- The database checks the Owner itself and runs as the person, so row
  rules apply too (tested: a manager is refused).
- It goes through the one-time-key door; a repeat answers without saving.

Tested
99_std61_clock_date (12), clock.test.tsx (3), 00_catalogue.

Can it be undone?
Yes. Switch it back on or off at any time. No data is changed or removed.
```
