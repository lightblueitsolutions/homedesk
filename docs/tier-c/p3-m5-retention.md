# Tier C review cards: Retention clean-up (Phase 3 step 16)

Cards from the Phase 3 loyalty thread (P3-M5; Phase 3 section 16 and Tier C list item 12, destructive). Decisions: DL-1700 to DL-1711. Tests: 60 database tests (97_retention: what is erased and what is kept, ended jobs only, the recycle bin, the storage removal queue, location limits, the 30-day ceiling, the per-company summary, a second run doing nothing, the Owner-only door with its ranges and preview, no direct writes, a failure in one company not stopping the others, two companies), the field test updated for the new summary and job name, and 14 unit and screen tests.

```
TC-P3M5-01  ·  Nightly removal of old job and proof photos
Phase list item: Phase 3, Tier C item 12; section 16
Area: Destructive operation (files)

What changes
Every night, job photos, photo checklist photos and proof-of-delivery
photos older than the company's limit (default 12 months) are erased,
on Completed or Cancelled jobs only. The record keeps no name and the file is queued
for removal from storage in the same change, then removed by the
existing nightly file removal, which confirms it is really gone. That
removal runs batches until the queue is empty (up to 40 seconds a
night), always taking a customer's removal first (DL-1712).

What could go wrong
- A photo the company still needs is removed.
- Something else is removed: customer photos, verification photos,
  order uploads, invoices.
- The record is erased but the file stays in storage forever.
How we guard against it
- Only the two named purposes, only past the limit, only on ended
  jobs (DL-1700 to DL-1702). Tested for every other purpose and for
  an open job.
- The erase and the removal queue are one change; the queue retries
  and shows failures (DL-053). Tested.

Can it be undone?
No. Removed photos cannot be brought back; that is the point of the
rule. The Owner sees the count before shortening the limit.

Recommendation
Approve, and confirm DL-1701 (verification photos and order uploads
are kept).
```

```
TC-P3M5-02  ·  Location history limit, at most 30 days
Phase list item: Phase 3, Tier C item 12; section 16; Phase 1 section 8.4
Area: Compliance data (location history)

What changes
The nightly run deletes location rows older than the company's limit
(7 to 30 days, default 30). It replaces the Phase 1 30-day job.

What could go wrong
- A company keeps location longer than staff agreed to.
- The old Phase 1 job and the new one both run, or neither does.
How we guard against it
- The database refuses more than 30 days for every writer, not only
  the screen (DL-1703). Tested.
- The Phase 1 job is unscheduled and the one clean-up is scheduled
  in the same change; both are checked by tests (DL-1708).

Can it be undone?
Deleted location rows cannot be brought back (as in Phase 1).

Recommendation
Approve.
```

```
TC-P3M5-03  ·  Who sets the clean-up limits
Phase list item: Phase 3, Tier C item 12; section 16
Area: Permissions

What changes
Settings, Company, Clean-up of old photos: the Owner only sees and
changes the two limits, through a server-only door.

What could go wrong
- A branch manager or anyone else shortens the limit and removes
  photos.
- A direct write to the table bypasses the ranges.
How we guard against it
- The door refuses anyone but the Owner; the screen is hidden from
  everyone else and the row is readable by the Owner only. Tested.
- Users have no write right on the table. Tested.

Can it be undone?
A change of limits can be changed back; photos already removed
cannot.

Recommendation
Approve.
```

```
TC-P3M5-04  ·  The run's summary and failures
Phase list item: Phase 3, Tier C item 12; section 16; Playbook scheduled jobs
Area: Activity log, scheduled jobs

What changes
One summary line per company per night with counts only. A company
whose step fails is undone in full, gets a failure line, and the run
goes on with the next company. Only one run works at a time.

What could go wrong
- The log leaks file paths or locations.
- One bad row stops the clean-up for every company.
- A half-done step erases records without queueing files.
How we guard against it
- Counts only; tested that no path is in the line.
- Each company runs in its own sub-step; tested with a forced
  failure: the other company is cleaned, the failed one is untouched.

Can it be undone?
Nothing to undo: the log is append-only.

Recommendation
Approve.
```

```
TC-P3M5-05  ·  What the clean-up never touches
Phase list item: Phase 3, Tier C item 12; section 16
Area: Money, points, activity log, staff documents

What changes
Nothing in these areas. This card records the guarantee.

What could go wrong
- A later change to the run reaches money, points, the activity log
  or staff documents.
How we guard against it
- The run writes to four tables only (attachments, file removals,
  location points, retention settings) plus appending to the log.
  Tested: payments, point entries, staff documents and customer
  photos are unchanged by a run (DL-1711).

Can it be undone?
Not applicable.

Recommendation
Approve.
```
