# P22-M4 Tier C review card: a person's cash is shown at one location

Decision: DL-5253. Migration: 20261230000900_cash_shown_once.sql (one read function, no row changes).
Tests: 85_money_cash_one_place.test.sql.

```
TC-P22M4-13  ·  Cash in hand is listed at one location only
Area: Money (reading only)

What changes
With a location picked, the cash page and Today listed everybody who had
ever taken cash at that location, with all the cash they hold today. A
person who moved from one location to another was counted at both. Now
each person and each outside driver stands at the location where they
last took cash.

What could go wrong
- Cash disappears from the page of a manager who should see it.
- Somebody sees cash of a location that is not theirs.
How we guard against it
- "Last took cash" looks only at the locations the reader may see, so a
  manager of one location still finds the person (tested).
- The reader's locations and the permission are asked as before (tested,
  another company too).
- A correction or money given back on an older payment does not move the
  person to that location (tested).
- No stored amount changes. For whoever sees every location, the total
  stays the same. An outside driver who took no cash at the locations a
  reader may see is no longer listed for that reader; until now a UPI
  payment there was enough to list cash taken elsewhere.
```
