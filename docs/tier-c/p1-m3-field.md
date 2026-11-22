# P1-M3 Tier C review cards: field and tracking

Draft cards from the field thread, for the lead's P1-M3 review pack. Pull request: draft, built on the jobs pull request (#9). Not merged.
Decisions: DL-080 to DL-085. Tests: 2,653 database tests (86 of them for field and tracking) and 183 unit and screen tests, all passing locally; browser width checks run in CI.

```
TC-P1M3-07  ·  Location, tracking links and map counts: tables and who can see them
Phase list item: Phase 1, items 1 and 2 (schema, row level security) · item 12
Area: Database, row level security

What changes
Three new tables. Location points: the latest point of each job, plus a
history only where the company keeps it and the person agreed. Tracking
links: only a fingerprint of each link, never the link itself. Map usage:
how many maps each company loaded per day. Nobody can write to these
tables directly; every change goes through a checked database action.

What could go wrong
- One company sees another company's locations.
- A field person sees where colleagues are.
- Someone with database read access rebuilds a live tracking link.
How we guard against it
- Row level security on every table, tested with two companies.
- A field person sees only their own points; the desk only its branches,
  and only with Dispatch or as branch manager.
- Links are stored as SHA-256 fingerprints; the column is not even
  readable by signed-in users.

Tested
86 database tests, plus the shared separation and catalogue tests for
every new table.

Can it be undone?
Yes, before real data exists. Afterwards tables are only added to.

Recommendation
Approve.
```

```
TC-P1M3-08  ·  Recording a field person's location
Phase list item: Phase 1, item 12 (location, 30-day history with consent)
Area: Field, privacy

What changes
While a job is in progress, the phone of the person being tracked (the
driver, or else the assigned staff) sends its location every 20 seconds
when moving and every 60 seconds when still. Nothing is sent before Start
or after Complete. The phone tells the person when location is shared and
when it is blocked. Only the latest point is kept, unless the company keeps
history and that person consented. Coordinates never go into the activity
log.

What could go wrong
- Staff are tracked off duty or outside the job.
- Someone sends fake points for another person's job.
- Location data piles up and is misused.
How we guard against it
- The database accepts points only from the tracked person, only on a
  started job in progress; the phone stops sharing when the job ends.
- Phone time is checked against the server clock; points under 8 seconds
  apart are skipped.
- History needs both the company switch and personal consent.

Tested
Database tests for: no point before Start, the wrong person refused, the
throttle, latest only versus history with consent, and no coordinates in
the activity log.

Can it be undone?
Yes. Switching history off stops it at once; points are removed by the
30-day clean-up (TC-P1M3-09).

Recommendation
Approve. Withdrawing consent stops new history at once; history already
kept goes with the 30-day clean-up (DL-083, to confirm with Ibrahim).
```

```
TC-P1M3-09  ·  Deleting location after 30 days
Phase list item: Phase 1, item 12
Area: Database schedule, retention

What changes
Every night at 02:15 a database schedule deletes every location row older
than 30 days, the latest point included, and logs per company how many
rows it removed. It also clears the record of wrong tracking link attempts
older than a day.

What could go wrong
- Location is kept longer than promised.
- The clean-up deletes business records.
How we guard against it
- The schedule is part of the database and tested; it catches up if a
  night is missed because it works on age, not on dates.
- It deletes only location rows and its own attempt log, never jobs.

Tested
Database tests for the deletion, the count in the log and the schedule.

Can it be undone?
Deleted points cannot come back. The 30 days can be changed later.

Recommendation
Approve.
```

```
TC-P1M3-10  ·  The customer tracking page and its link
Phase list item: Phase 1, item 12 (tracking link expiry) · section 8.3
Area: Public page, security

What changes
Desk or field staff send the customer a WhatsApp message with a link. The
page shows the branch trade name, "Tracking by HomeDesk", the delivery
address, the driver's latest point on a map and, only when the company
shares contacts, the driver's name, phone and vehicle number. Sending
again makes a new link and switches the old one off. Once the order is
completed or cancelled the page shows only that and the branch name.

What could go wrong
- A stranger guesses links and follows staff.
- An old link keeps showing a person's location.
- The page shows more than the customer should see.
How we guard against it
- Links are 32 random characters; 30 wrong tries in 15 minutes block that
  address. Pages are not indexed by search engines and send no referrer.
- No location after completion or cancellation, or for a replaced link.
- Before the driver starts, the page shows only how many other jobs come
  first, not where the driver is.

Tested
Database tests for each state, the old link switched off, external driver
refused, the contact sharing switch and the attempt limit.

Can it be undone?
Yes. A link can be switched off by sending a new one; the page can be
turned off by a code change.

Recommendation
Approve.
```

```
TC-P1M3-11  ·  Dispatch, vehicle clash and completing from the phone
Phase list item: Phase 1, item 6 (jobs) · sections 7.6 and 8.1 · DL-012
Area: Jobs, field

What changes
A Dispatch panel chooses staff, team, transport, vehicle and driver or
external driver. A vehicle already out on another job needs a reason to
send it anyway, which is logged and sent to the branch managers. On the
phone, Start and Complete follow the jobs rules, including the company
switch "Only the assigned field person may complete". The proof note and
proof photo are saved before completing when the workspace needs proof.

What could go wrong
- Two jobs go out in one vehicle without anyone noticing.
- Someone completes a job they were not on.
- A job is marked done without the proof the company asks for.
How we guard against it
- The clash is checked in the database; the reason is required and logged.
- Completion goes through the jobs module's stage rules (DL-012).
- Completion is refused until the proof is there.

Tested
Database tests for the clash, the reason, the notification, Start by the
team only, the completion rule and the proof note saved on completion;
the proof check itself is in the jobs tests.

Can it be undone?
Yes. Dispatch can be changed; stage changes are recorded in the history.

Recommendation
Approve.
```
