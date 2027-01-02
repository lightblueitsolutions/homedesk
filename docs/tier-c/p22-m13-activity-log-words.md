# Tier C review card: the activity log keeps ratings and words apart (P22-M13)

Decision: DL-6047. Migration: 20270109050000_activity_log_keeps_ratings_apart.sql (five logging rules made stricter, one more read rule on the activity log). No row changes: lines that were written before stay as they are, and are shown to fewer people. Can be put back.
Tests: 99_m13_activity_log_words.test.sql (8 of its 15 checks fail without the change).

```
TC-P22M13-15  ·  The activity log keeps ratings and words apart
Area: Personal data

What changes
- The activity log says that a rating came in, but no longer its stars and
  words. Lines from before are shown only to people who may see ratings.
- Reasons and answers in own words are no longer copied into the log. It
  says that the field changed, by whom and when.

What could go wrong
- Reasons that were copied into the log before this change stay there. The
  log is sealed: nobody can change it, and this does not try to.
- Somebody misses a detail in the log that they looked for there.
How we guard against it
- The rating, the reason and the answer still stand in the record itself,
  for the people who may open it.
- A test checks every table that holds such words.

Not touched: who may see ratings (the company's own setting), who may read
the activity log, and the reasons for taking away a flag, an address or a
note, which the log keeps on purpose.

Recommendation: Approve
```
