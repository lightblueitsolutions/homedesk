# P1-M2 Tier C review cards: customers

Draft cards from the customers thread (T5), for the lead's P1-M2 review pack. Pull request: see the customers PR (based on the core schema branch, PR 3). Not merged.
Card ids TC-P1M2-01 to 06 (the settings thread uses 11 to 13).

```
TC-P1M2-01  ·  Customer records
Phase list item: Phase 1, item 5
Area: Schema

What changes
HomeDesk gets its customer records: the customer, their addresses, notes,
flags (VIP, difficult address, and any list the company sets up), photos,
and a shared table of India pin code centres for map positions. Each
company names its customers its own way (Demo Healthcare says "Patient").
A customer belongs to the whole company, not one branch, so any branch
finds the same record. One mobile number = one customer in a company.

What could go wrong
- Two records for the same person, so history is split.
- A customer's details are lost by mistake.
- Personal details leak into the activity log.
How we guard against it
- The database refuses a second customer with the same mobile in a company.
  Numbers are cleaned first (+91, spaces, leading 0), on screen and in the
  database, so "098111 00001" and "9811100001" are the same person.
- Nothing can be deleted. Notes, addresses and photos are soft deleted with
  a reason; flags are closed, not removed.
- Name, mobile, address, notes and file names are written to the log as
  [hidden]: you see who changed what, not the value (DL-052).

Tested
92 customer database tests pass (part of 1,136 in total).

Can it be undone?
Yes, with effort: new tables; nothing is live yet.

Recommendation
Approve. Matches Phase 1 section 5.2 and Build Brief 3.6 (DL-050).

Try it
Customers > Directory and the customer page, in the preview with sample data.
```

```
TC-P1M2-02  ·  Each company sees only its own customers
Phase list item: Phase 1, items 2 and 5
Area: Tenant separation

What changes
Every customer table has row level security. A user sees customers only of
their own company, and only with "View customers" (full = all; own = only
the customers of their own jobs). Photos are stored in a private folder per
company and served only through links that expire after 10 minutes.

What could go wrong
- Company B reads or changes company A's customer, note or photo.
- A photo link is shared and stays open forever.
How we guard against it
- The database checks the company on every read and write, and every link
  between records also checks the company.
- The file store checks the company folder and that the user may see that
  customer. No public links.
- Until jobs exist, "own" sees no customers at all (safe side, DL-055).

Tested
The two-company tests probe every new table: company A cannot read, add,
change or move company B's rows, the same mobile can exist in both
companies, and A cannot read or upload B's files.

Can it be undone?
Yes: rules can be tightened by a later migration.

Recommendation
Approve.

Try it
Not clickable: this is the database's own wall.
```

```
TC-P1M2-03  ·  Merge two customers
Phase list item: Phase 1, item 6 (destructive action)
Area: Data change

What changes
A person with "Merge customers" picks the record to keep and the duplicate,
sees a preview of what moves, and gives a reason. Everything linked to the
duplicate moves to the kept record (DL-051).

What could go wrong
- The wrong two customers are merged.
- History is lost in the move.
- A job made later still points at the old record.
How we guard against it
- A preview shows both records and the counts before anything changes.
- The duplicate is never deleted; it is marked "merged" and points at the
  kept record. Searching its old mobile lands on the kept record.
- Every table that links to a customer is found automatically, so tables
  added later (jobs, invoices) are moved too.
- Each merge is logged with who, when and why.

Tested
Merge moves addresses, notes, flags and photos, closes repeated flags,
keeps one default address, flattens earlier merges, refuses merging into
itself or across companies, and is refused without the permission.

Can it be undone?
No, not from the screen. The log keeps what moved, so support could
reverse it by hand.

Recommendation
Approve.

Try it
Open a customer > Merge.
```

```
TC-P1M2-04  ·  Change a customer's mobile
Phase list item: Phase 1, item 6
Area: Data change

What changes
The mobile number can be changed only through its own action, with
"Change customer mobile" and a reason. A normal edit cannot change it.

What could go wrong
- A number is changed to one another customer already has.
- Nobody can tell later what the old number was.
How we guard against it
- If the new number belongs to another customer, the change is refused and
  the screen offers "Merge instead".
- The log records the change with both numbers masked (last 4 digits).

Tested
Refused without the permission or a reason; refused on a clash; logged
masked; the old number never appears in the log.

Can it be undone?
Yes: change it back the same way.

Recommendation
Approve.

Try it
Open a customer > Change mobile.
```

```
TC-P1M2-05  ·  Anonymise a customer
Phase list item: Phase 1, item 6 (compliance)
Area: Data removal

What changes
When a customer asks to be forgotten, a person with "Anonymise customer"
types REMOVE and gives a reason. The name becomes "Removed Patient" (the
company's own label), mobile, other phone and date of birth are emptied,
addresses, notes and photo records are erased in place, and photo files
are deleted from storage. This also covers records merged into them
(DL-053).

What could go wrong
- The wrong customer is wiped.
- Jobs and money history break.
- Details survive somewhere (log, old merged record, photo file).
How we guard against it
- Typing REMOVE plus a reason; refused without the permission.
- The customer row stays, so jobs and payments keep their history.
- The log never held the details (DL-052); merged records and files are
  cleared too.

Tested
Anonymise clears every detail, erases children of merged records, returns
the files to delete, refuses without permission, without REMOVE, and
across companies, and the record can no longer be edited.

Can it be undone?
No. That is the point.

Recommendation
Approve.

Try it
Open a customer > Remove personal details (sample data only).
```

```
TC-P1M2-06  ·  Import customers from a spreadsheet, and the demo seed
Phase list items: Phase 1, items 5 and 16
Area: Bulk data, seed

What changes
A person with "Import customers" uploads a CSV (up to 5,000 rows), matches
the columns, sees a dry run and then imports (DL-056). The seed adds three
sample customers to Demo Healthcare and one to the test company, with made
up names and numbers.

What could go wrong
- An import overwrites good data with bad.
- A huge file slows everything down.
- Real customer details end up in the seed.
How we guard against it
- An existing customer is only filled in where empty; nothing is overwritten.
- Bad rows are skipped and listed with the reason, downloadable as a CSV.
- More than 5,000 rows is refused. The dry run changes nothing.
- Seed data is invented and safe to run twice.

Tested
1,000 rows with 10 bad ones: 989 added, 1 updated, 10 listed as errors.
5,001 rows refused. Seed runs twice without errors.

Can it be undone?
An import can be fixed by hand or merge; the seed only touches demo data.

Recommendation
Approve.

Try it
Customers > Import.
```
