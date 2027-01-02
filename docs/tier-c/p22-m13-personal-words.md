# Tier C review card: "Remove personal details" reaches every place (P22-M13)

Decision: DL-6046. Migration: 20270109040000_personal_words_removed_everywhere.sql (one new step in the removal, the guards that let words be taken away, four "removed on" columns). No existing row changes: no customer was removed before this. The code can be put back; words that were removed cannot, as before.
Tests: 99_m13_personal_words.test.sql (fills every place, removes the person, then searches the whole database), screens.test.tsx of leads and SMS.

```
TC-P22M13-14  ·  "Remove personal details" reaches every place
Area: Personal data

What changes
- When the Super Admin removes a person's details, their name, number and
  what was written about them also go from leads, calls, bookings,
  messages, complaints, ratings, recurring orders and finished orders.
- The records stay, with dates, stars, status and amounts.
- An open lead of that person ends.
- An order that came in without a number, and then got the number of a known
  customer, leaves no second record of that person behind.

What could go wrong
- Something of another customer with the same number goes too.
- Records that must never change could be changed.
How we guard against it
- A record that belongs to somebody else is left alone, and this is tested.
- Words can only be taken away, only during a removal, and never in
  money, points or the activity log.
- A test names every table that can hold such words. A new table fails it
  until somebody decides what happens there.

Not touched: payments and points, orders that are still open, who may
remove details, the question before it.

Recommendation: Approve
```
