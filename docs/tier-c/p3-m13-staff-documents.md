# Tier C review cards: Staff documents (Phase 3 step 12, section 13)

Cards from the staff documents thread. Phase 3 Tier C list item 9 ("Staff documents access and view log"). Decisions: DL-1470 to DL-1479. Migration 20261201400000_p3_staff_documents.sql. Updated after the independent review (B1, S1 to S3). Tests: 77 database tests (99_staff_documents: the private bucket and its single add-only rule; nobody writes rows directly; who may add, open, correct and remove; every open logged in the view log and the activity log with the visitor address and without the number; a file counts only when stored at its size; removal is a mark and stays; the staff member never sees the number or opens; the other company sees and touches nothing; the expiry notice to the Owner, once, armed again by a new date; unfinished uploads; document types), 12 unit and screen tests (including the 60-second link, asked only after the door logs the view), and a browser test (a field staff member uploads their licence on a 375 px phone; the Owner opens it through a short-lived link and sees who opened it; field staff cannot reach the list).

```
TC-P3M13-01  ·  Staff documents: records, columns and activity log
Phase list item: 9 (Staff documents access and view log)
Area: Schema, compliance data

What changes
Staff documents (ID proof, driving licence, vehicle papers, other)
are recorded with type, number, expiry date and a file. This step adds
three columns to its own table: file type, file size, removal reason.
Adding, correcting and removing are logged with the number, the file
place and the removal reason hidden. Every opening is logged in the
document's view log and in the activity log ("viewed", no details).

What could go wrong
- A document number or reason leaks into the activity log.
- A record is edited or deleted to hide something.
How we guard against it
- The number, file place and reason are marked hidden in the log;
  a test checks the number never appears.
- Signed-in users cannot write the table at all; changes go only
  through the server door. Records are never deleted, the file and
  owner of a record never change. Tested.

Can it be undone?
Yes. New columns only; nothing existing changes.

Recommendation
Approve.
```

```
TC-P3M13-02  ·  Separate private storage for staff document files
Phase list item: 9
Area: Compliance data, storage

What changes
A new private file store just for staff documents (photos and PDF,
up to 5 MB). A person may only add the one file the database just
recorded for them, within an hour, once. Nobody can read, replace or
delete a file directly. Opening a file: the database first writes the
view log, then the server makes a link that works for 60 seconds.
A document counts only when its file has really arrived at its size.

What could go wrong
- Someone reads a file without the view being logged.
- Someone puts a file in another person's folder or overwrites one.
- The 60-second link is forwarded.
How we guard against it
- There is no read rule on the store at all: the only way to a file
  is the logged door. Tested (the store has one rule: add).
- The add rule checks company, the person, the exact recorded place
  and that no file is there yet. Tested.
- The link lasts 60 seconds and is made per opening, each one logged.

Can it be undone?
Yes. Files are kept; the store can be closed without losing anything.

Recommendation
Approve.
```

```
TC-P3M13-03  ·  Who may see and open staff documents
Phase list item: 9
Area: Permissions, compliance data

What changes
Only the Owner and roles with "View staff documents" (nobody by
default; the Owner can give it) open files and see numbers, for staff
they can see (their branches). A non-Owner never sees an Owner's
documents. Every staff member can add their own documents from the
phone ("My documents") and sees their own list without the number and
without opening. Section 13 decides this; the thread note suggested
branch managers too, which the section does not allow.

What could go wrong
- A branch manager or colleague opens someone's ID proof.
- Another company's staff see anything.
How we guard against it
- The database checks the permission and staff visibility on every
  read and every action, not only the screen, including direct reads
  of the tables and of the view log (fixed after review B1). Tested
  for Owner, branch manager with and without the permission (never
  the Owner's documents), receptionist, field staff and the other
  company's Owner.

Can it be undone?
Yes. The Owner can take the permission away at any time.

Recommendation
Approve.
```

```
TC-P3M13-04  ·  Removing a staff document (never deleted)
Phase list item: 9 (and section 16: "until the Owner removes them")
Area: Destructive actions, compliance data

What changes
Only the Owner removes a document, with a reason. The record, its
view log and the file are kept; nobody can open it any more. A
removed document stays removed. The person who started an upload
that never finished can clear it.

What could go wrong
- A document disappears without trace.
- Someone other than the Owner removes evidence.
How we guard against it
- Removal is a mark (when, who, why); deleting is refused by the
  database for everyone. Tested.
- The database refuses removal by anyone but the Owner. Tested.

Can it be undone?
No, by design a removal stays (it is kept in the records). The
document can be added again.

Recommendation
Approve.
```

```
TC-P3M13-05  ·  Expiry notice to the Owner
Phase list item: 9 (section 13: expiry alert 30 days before to OW)
Area: Compliance data, notifications

What changes
Every night at 08:00 India time, each active Owner gets one bell
notice per document that expires within 30 days (or has expired),
with the type, the person's name and the date. Changing the date
sends a new notice when the new date comes near.

What could go wrong
- The Owner is never told, or is told every night.
- The notice reaches someone else.
How we guard against it
- Each document is announced once; a new date arms it again. Tested.
- Only active Owners of the same company receive it: a branch
  manager with the permission and the other company's Owner get
  nothing. Tested.
- No notices about staff who have been disabled. Tested.

Can it be undone?
Yes. Stopping the nightly job stops the notices.

Recommendation
Approve.
```
