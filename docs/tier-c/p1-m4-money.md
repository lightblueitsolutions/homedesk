# P1-M4 Tier C review cards: money

Cards from the money thread (Phase 1 step 8, section 9). Pull request: draft, built on the jobs branch (#9). Decisions: DL-090 to DL-097. Tests: 158 money database tests (file 85), 37 tests for the review fixes (file 87) and a speed test at 20,000 jobs (file 86), inside a full suite of 2,942 database tests, all passing locally; 18 money unit and screen tests; browser width checks run in CI.

Changed after the independent review (reviews/p1-m4-pr15-money-review.md): B1 a day still to come can no longer be closed (card 07); S1 and S2 advances follow the assigned-person rule and cannot be more than a known bill (card 03, DL-098); S3 the person cash is booked to is told (card 03); S4 the override has a screen and covers a whole trip (card 06); S5 the handover confirm takes its locks in the same order as a new start (card 04); N1 to N3, N6, N7 fixed. After the re-review (reviews/p1-m4-pr15-money-rereview.md): N8 a day long before the branch had money can no longer be closed (card 07, test file 88); N9 DL-098's wording now says "on the job" starts at assignment.

```
TC-P1M4-01  ·  Money tables: bills, invoice rows, delivery fee, payments
Phase list item: Phase 1, item 8 (money), sections 9.1 to 9.3
Area: Database, money

What changes
New tables for invoice rows, the delivery fee, payment lines, handovers,
handover attempts, day closes and driver limit overrides. A trip is one bill.
Every row carries the company, the branch, the business day, who wrote it and
a one-time key. Nothing is ever edited or deleted: a mistake is a correction
line with a reason. Payments point at the payment mode and can never lose it
(a used mode cannot be deleted and is marked used on its first payment).

What could go wrong
- Someone changes an amount after the fact to hide a mistake or theft.
- A double tap saves a payment twice.
- A customer merge or a mode change rewrites old money.
How we guard against it
- Update and delete are refused on every money table, even for the server key
  and the database owner; only the invoice number (a typo) and a handover
  attempt's status have narrow, checked changes.
- Every form carries a one-time key; the same key saves once.
- Merges never touch money rows; payments keep their mode for ever.

Tested
Database tests for append-only rules on every table, one-time keys, the bill
of a trip, the payment mode lock, and catalogue checks.

Can it be undone?
Yes before real data. Afterwards tables are only added to.

Recommendation
Approve.
```

```
TC-P1M4-02  ·  Who may see money, and the one door for every money change
Phase list item: Phase 1, item 8 · sections 4.6, 9.1, 9.5
Area: Row level security, permissions

What changes
Reading: bills and payments for people with "View queue" or "View all cash"
in their branches, and for the people on the job; handovers only for the two
people in them and Level 2; day closes for people with a money permission and
the branch in-charge. Writing: nobody may write a money table directly. Every
change goes through one server-only database call that acts as the person's
live session, checks the permission again (Record payments, Make money
corrections, Receive cash, View all cash, Close the day) and logs their
verified internet address.

What could go wrong
- One company sees another company's money.
- A field person sees other people's cash.
- Someone calls a money function directly and skips a rule.
- A role without the permission still records money (found by our own test:
  a missing permission gave "unknown" instead of "no", which let a verifier
  add an invoice row; fixed, every check now says no when in doubt).
How we guard against it
- Row level security on every table, tested with two companies.
- No money function can be called by a signed-in user; only the read screens.
- The door is open only to the server key, and the server key cannot write
  the tables either.

Tested
Door lockdown tests, two-company tests on every read, Level 1 versus Level 2,
every built-in role.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M4-03  ·  Taking payments: advance, final, split, refund, correction
Phase list item: Phase 1, item 8 · section 9.3 · requirement 7 (DL-012, DL-013)
Area: Money

What changes
The job sheet has a payment panel: invoice rows typed from the company's own
billing software, "No invoice", the delivery fee, and every payment. Advance
before completion; final for the balance, split across modes as several
lines; refund only of what was paid above the bill, with a reason. Each
payment says who holds the money: someone on the job (field cash), the person
at the desk, or the external driver. When the desk books cash to someone else,
that person is told and their cash screen shows who recorded it. With "Only the
assigned field person" on, only the assigned person takes an advance or the
final payment while someone is on the job, which starts as soon as someone is
assigned (DL-098). Completion now needs invoice
rows (or "No invoice") and the balance paid.

What could go wrong
- More is taken than is due, or refunded than was paid.
- A payment in a switched-off or Phase-2 mode (Pay Later, points).
- Field staff record money on jobs that are not theirs.
- A job is completed with money still owed.
How we guard against it
- The database refuses more than due (final payments, and advances once the
  bill is known), more than overpaid, locked or switched-off modes, and
  collectors who are not on the job.
- Cash booked to a colleague notifies them, so it cannot be parked unseen.
- "Record payments" at own scope covers only the person's own jobs.
- Completion blockers "invoice_missing" and "balance_due".

Tested
Every acceptance line of section 9.8 as a database test, including split
payment, UPI not counting as cash, a custom cash-like mode, DL-012 and DL-098,
the advance cap, the collector notice, refunds on cancel and corrections.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M4-04  ·  Cash handover with a 6-digit code
Phase list item: Phase 1, item 8 · section 9.5 · assumptions 4 and 5
Area: Money, security

What changes
At the desk, staff pick who is handing over, count the cash (all or part) and
tap "Show code". The field person types the code on their phone; the handover
is saved for both, and both are told. The code works for 2 minutes and 5
tries. External drivers have no app: their cash is recorded without a code
and marked "Driver not verified in app".

What could go wrong
- The desk records a handover the field person never made.
- Someone guesses the code.
- The code leaks from the database.
- A handover is counted twice, or more cash is handed over than held.
How we guard against it
- Only the field person can type the code; the desk is refused.
- 6 digits from a secure random source, 5 tries, 2 minutes; then start again.
- Only a salted hash is stored, in a table nobody can read.
- One waiting attempt per person; the amount cannot exceed cash in hand and
  is checked again at confirm (a change in between asks for a new count).
- Starting again and confirming take their locks in the same order, so the
  desk tapping "Show code" while the code is typed waits instead of failing.
  (Checked by reading the lock order; the test runner has one connection, so
  there is no automated two-person test.)

Tested
Wrong code five times, expiry, partial handover, the desk typing the code,
the code never stored in plain text, notifications to both people.

Can it be undone?
A Level 2 reverse entry with a reason (TC-P1M4-05). The handover stays.

Recommendation
Approve.
```

```
TC-P1M4-05  ·  Level 1 and Level 2 cash access, reverse entries, desk statement
Phase list item: Phase 1, item 8 · sections 9.1, 9.5 · assumption 4
Area: Money, permissions

What changes
Level 1 ("Receive cash handovers") receives cash and sees only their own desk
statement. Level 2 ("View all cash and overdue") sees every desk statement of
their branches, the cash overview (staff cash, overdue, external driver cash
above the limit, waiting handovers) and may make a reverse entry with a
reason, never more than the handover. A child branch's in-charge may receive
cash or close the day when the Owner switched that on for the branch.

What could go wrong
- A receptionist sees colleagues' takings.
- A reverse entry hides cash.
How we guard against it
- The statement and overview check the level and branch in the database.
- Reverse entries need Level 2 and a reason, are logged, show on both
  statements and in the day's corrections list; the original stays.

Tested
Level 1 versus Level 2 reads, other-branch and other-company refusals, the
reverse entry rules.

Can it be undone?
Yes (a reverse entry is itself a record; its own mistakes are fixed the same
way).

Recommendation
Approve.
```

```
TC-P1M4-06  ·  Cash overdue reminders and the external driver cash limit
Phase list item: Phase 1, item 8 · sections 9.4, 9.5, 9.7 · assumption 6
Area: Money, dispatch, notifications

What changes
Cash held longer than the company's hours (default 12) is overdue: the
person, their branch managers and Level 2 users are told, at most once a day.
A job not yet paid cannot be given to an external driver who holds more cash
than the company limit (default 5,000) unless a branch manager records an
override with a reason; branch managers are told when a driver crosses it. The
override is on the job sheet ("External driver cash limit", managers only) and
covers the whole bill, so one override lets every job of a trip go to the
driver. The dispatch screen can show the same step.

What could go wrong
- Reminders flood people every 15 minutes.
- Dispatch quietly gives cash jobs to a driver who owes too much.
How we guard against it
- Each reminder is recorded and sent once per day per person.
- The limit is a rule on the jobs table, so every way of setting the driver
  obeys it; overrides are per job and driver, logged with the reason.

Tested
Overdue after 13 hours, the second run the same day sends nothing, the limit
refuses, only the manager overrides, one override covers the trip, the desk is
not offered it, the alert is sent once.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M4-07  ·  Day-end close
Phase list item: Phase 1, item 8 · sections 9.6, 9.7
Area: Money

What changes
One close per branch per day, by people with "Close the day" or the
in-charge with the closer switch. The screen lists what is still open (jobs
in progress, numbers pending, field and driver cash, corrections and refunds
of the day), the expected desk cash, the counted amount and the difference;
a difference needs a reason. After the close, new money counts for the next
day. A missed day can be closed later; from 7 AM the closers are reminded.

What could go wrong
- A payment lands in a day while it is being closed.
- A day still to come is closed by mistake, pushing all new money onto
  future dates.
- A closed day is changed.
- The difference is hidden.
How we guard against it
- The close takes the branch's money lock alone; writers wait.
- Only today or an earlier day can be closed. After today is closed, money
  counts for tomorrow, but tomorrow can be closed only once it has started.
- A missed day can be closed up to 31 days back, or further back only to the
  branch's first money, so mistyped old dates do not clutter recent closes.
- Day closes are append-only and unique per branch and day.
- A difference needs a reason, kept with the close and shown in recent
  closes.

Tested
Close with and without a difference, closing twice, money after the close,
closing tomorrow refused after today, in-charge closing, the reminder.

Can it be undone?
No for the close itself (it is the day's record). Mistakes are corrected on
the next day with corrections.

Recommendation
Approve.
```
