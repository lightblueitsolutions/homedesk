# P1-M8 Tier C review cards: Order uploads

Ibrahim's request of 23 Nov 2026: per workspace, the company can ask for a photo or file on orders and on recurring orders, optional or mandatory. Decisions: DL-400 to DL-409. Tests: 65 database tests (92_order_uploads), the shared catalogue and two-company separation gates (the new table is covered automatically), 4 unit and screen tests, real browser upload tests with 2.5 MB and 3.5 MB photos (tests/e2e/order-uploads.spec.ts) and the width, checkbox and accessibility gates on the new settings screen and the job sheets.

```
TC-P1M8-01  ·  Upload rules per workspace (new table, settings screen)
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Database schema, permissions

What changes
A new table holds two upload rules per workspace: one for one-off orders,
one for recurring orders. Each says: on or off, needed or optional,
photos only or photos and PDF, most files (1 to 10), the stage it is
needed before (Completed unless another is picked), and an instruction.
The database makes both rules (switched off) for every workspace,
including all existing ones. Settings, Order uploads switches them,
with toggles only.

What could go wrong
- Someone without "Manage settings", or another company, changes a rule.
- A rule is pointed at another workspace's stage, at New or Cancelled.
- Rules are added twice or deleted.
How we guard against it
- Only "Manage settings" can change a rule; everyone in the company can
  read them (screens need them). Tested both ways and across companies.
- The database refuses a stage of another workspace, New and Cancelled,
  and never lets a rule move to another workspace or order kind.
- Nobody can add or delete rules; the database makes exactly two.
- Every change is in the activity log.

Can it be undone?
Yes. Switching a rule off restores today's behaviour at once.

Recommendation
Approve.
```

```
TC-P1M8-02  ·  Order photos and files (compliance data): add, view, remove
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Compliance data (customer photos and files), storage

What changes
Order uploads are stored like every other HomeDesk file: in the private
file store, in the order's own folder, under a random name, opened only
through 10-minute links. They are added and removed only through one
server-only door that records who did it and from which internet
address. The phone or browser sends the file straight to private
storage with a one-time ticket that storage grants only if its rules
allow this person to add that recorded file (no 1 MB server limit, no
service key). The same now applies to job photos, verification photos
and proof of delivery. Removing needs a reason and goes to the recycle bin (90 days,
restorable); nothing is hard-deleted.

What could go wrong
- A file is seen by another company or by staff not on the order.
- A harmful or oversized file is stored.
- A needed file is quietly removed after the order moved on.
How we guard against it
- The database checks the company, the order and the person; tested with
  another company and a field person not on the order.
- Photos (JPEG, PNG, WebP, HEIC) and, where allowed, PDF only; the
  company's largest file (5 MB at most); the rule's most files; checked
  in the database, not only the screen.
- The last file of a needed rule cannot be removed once the order is past
  the stage (add the replacement first). A person's own database
  statement can never change an order upload.

Can it be undone?
Yes. Removed files are restorable from the recycle bin for 90 days;
the feature switches off per workspace.

Recommendation
Approve.
```

```
TC-P1M8-03  ·  An order cannot move on without its needed upload
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Database rules on orders

What changes
When a rule is needed, the database refuses any forward move of the order
to the needed stage or past it until a file is really in storage, from
any screen or module. "Complete" lists "Add the order photo or file
first" in advance, on the job sheet and the phone.

What could go wrong
- Orders get stuck (for example cancellations blocked).
- A file that never finished uploading satisfies the rule.
How we guard against it
- Moving back, putting on hold and cancelling are never blocked. A move
  out of On hold counts as forward, so On hold cannot skip the rule.
  Tested.
- A file counts only when storage really holds it. Tested.
- Switching the rule off releases every order at once.

Can it be undone?
Yes. Switch the rule off, or make it optional.

Recommendation
Approve.
```

```
TC-P1M8-04  ·  Fix: job photos and proof of delivery now reach storage
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Storage access rules (compliance data)

What changes
Found while building: the storage rule only allowed customer-folder
paths, so every job photo, verification photo and proof of delivery
photo was refused by storage since the jobs module was built. The rule
now also accepts a job's own folder, for people who may see that order
in their own company, for files recorded against that order (so files
stay openable when a walk-in order later moves to an existing
customer). Customer files keep exactly the old rule.

What could go wrong
- Staff who should not see an order's photos can open them.
How we guard against it
- The person must be able to see that very order (same check as the job
  sheet), in their own company, and the file must be recorded against
  that order. Tested: another company (adding and reading), someone who
  did not record the file, and a field person not on the order are
  refused; the field person assigned to it can open it.

Can it be undone?
Yes. The earlier rule can be restored; no data depends on it.

Recommendation
Approve.
```

```
TC-P1M8-05  ·  Demo data: optional prescription photo on Pharmacy delivery
Phase list item: none (seed data)
Area: Seed data

What changes
Demo Healthcare's Pharmacy delivery asks for an optional "Photo of the
prescription, if the customer has one" on one-off orders, so the panel
can be tried in previews. Optional, so no demo order is blocked.

What could go wrong
- Nothing for real companies: it touches only the demo company's rule.

Can it be undone?
Yes. Switch the rule off in Settings, Order uploads.

Recommendation
Approve.
```

```
TC-P1M8-06  ·  Largest file and most files, set by the company
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Compliance data (customer photos and files), settings

What changes
Ibrahim's request: each upload rule gets "Largest file", 1 to 5 MB,
5 MB by default, which the company sets in Settings, Order uploads,
beside "Most files on one order" (1 to 10). 5 MB is the platform
ceiling: the private file store refuses anything larger for every
company.

What could go wrong
- Someone sends a larger file than the company allows, or more files.
- A company sets a limit above the platform ceiling.
How we guard against it
- Checked three times: on the screen before sending (the person sees
  the file's size and the limit), on the server before a ticket is
  asked for, and in the database when the file is recorded.
- A file counts, and shows as added, only when storage holds it at
  exactly the size recorded; a larger file sent with the ticket never
  satisfies a rule. Tested.
- The database refuses a limit above 5 MB or below 1 MB. Tested. Only
  "Manage settings" can change it, and the change is in the activity log.

Can it be undone?
Yes. Set the limit back to 5 MB; files already added are never removed
by a lower limit.

Recommendation
Approve.
```
