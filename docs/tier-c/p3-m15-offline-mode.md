# Tier C review cards: Offline mode for field screens (Phase 3 step 15)

Phase 3 step 15 (P3-M5 "Hard parts"; Phase 3 section 15; Tier C list item 11 "Offline sync, latest-wins rule, no lost or doubled payments"). Decisions: DL-1570 to DL-1589. Tests: 99_offline_mode (database: the switch, what the phone keeps, replay with every rule again, resends, latest wins both ways, payments never doubled and never lost from view, conflict review, append-only receipts, two-company separation), races 18 and 19 in the two-connection race checks, and unit tests for the phone's change shapes and rules.

Web only: the browser's own storage on the phone and the existing page script. No app-store app.

```
TC-P3M15-01  ·  Offline mode: what changes in the database
Phase list item: Phase 3 Tier C item 1 and 11 (schema)
Area: One new table, one new company setting, one new log trigger

What changes
- Company setting "Offline mode", off by default.
- New table "offline changes": one receipt for every change a phone
  made offline and sent later (what it was, when it was made, when
  it arrived, what happened). Rows can never be changed or deleted.
- A review of an offline conflict is now written to the activity log.
- The conflict table from the Phase 3 schema is used as planned.

What could go wrong
- Another company reads the receipts.
- A receipt is edited to hide what happened.
How we guard against it
- Row level security by company; the person reads their own, desk
  staff read their branch's; tested with two companies.
- Receipts and conflicts are written only by the server door; nobody
  signed in can write, change or delete them. Tested.

Can it be undone?
Yes: switch offline mode off. Receipts stay (they are a record).

Recommendation
Approve.
```

```
TC-P3M15-02  ·  Offline mode: sending changes made without a connection
Phase list item: Phase 3 Tier C item 11
Area: Login and permissions, tenant separation

What changes
When the phone is back online it sends each waiting change, in the
order made, through one server-only door. The door acts as the
person's live sign-in and runs the same checks as the online screen:
the company, that the job is the person's own, the permission and the
stage and money rules. Allowed offline, and nothing else: see today's
own jobs, start and complete them, record payments, add the proof
note and photos. Only the Owner switches offline mode on or off.

What could go wrong
- A phone sends a change for another company's job, or a job that is
  not the person's.
- One person's waiting change is sent as another person's on a shared
  phone.
- A cash handover, new customer, points, voucher or setting is made
  offline.
How we guard against it
- Nothing the phone says about itself is trusted; the live sign-in
  decides. Other company: refused. Not on the job: refused. Tested.
- Each change carries its owner; it must match the live sign-in, or
  it is refused (and stays on the phone for its owner). Tested.
- The door takes only start, complete, note and payment. Tested.
- With offline mode off, new changes are refused and stay on the
  phone; nothing is lost.

Can it be undone?
Yes: switch it off. Saved changes are normal job records.

Recommendation
Approve.
```

```
TC-P3M15-03  ·  Offline mode: "the latest change wins" and the review log
Phase list item: Phase 3 Tier C item 11
Area: Data integrity

What changes
If someone changed the job while the phone was offline, the later
change wins. If the desk's change was later, the phone's change is
not used; if the phone's change was later, it is used. Either way the
change that lost is kept in "Offline changes to review" for the branch
manager, with both values, who made it and when. The Owner or the
branch manager marks each one reviewed; that is logged.

What could go wrong
- A phone with a wrong clock "wins" over a newer desk change.
- A desk change disappears without anyone knowing.
- Field staff hide a conflict by marking it reviewed.
How we guard against it
- A phone time in the future counts as the time it arrived. Tested.
- Every lost change is kept, both ways. Tested for stage and note.
- Only the Owner or the branch's manager can mark it reviewed; field
  staff and reception are refused. Tested.

Can it be undone?
Yes: a lost change is in the log; the manager can redo it.

Recommendation
Approve.
```

```
TC-P3M15-04  ·  Offline mode: payments never lost or doubled
Phase list item: Phase 3 Tier C item 11 (money)
Area: Money

What changes
A field person can record a payment on their own job without a
connection. Each payment gets its own id on the phone, which is also
its one-time key in HomeDesk. When it arrives, every money rule
applies again. Payments are always added, never "overwritten".
Never offline: Pay Later, points, refunds, cash handover.

What could go wrong
- The same payment arrives twice (two tabs, a retry) and is counted
  twice.
- Two payments arrive together and pass the bill.
- A payment is refused on arrival and the money is forgotten.
How we guard against it
- Same id twice, even at the same moment: one payment, one receipt.
  Tested in the database and with two live connections at once.
- Two payments of 700 on a bill of 1,000 at once: 700 recorded, the
  other refused. Tested with two live connections.
- A refused payment is kept in the review log with amount, mode and
  reason; the phone tells the person to tell their desk. Tested.
- This includes a payment on a job taken off the person while the
  phone was offline: nothing recorded, but a receipt and a review row
  for the branch manager. Tested.

Can it be undone?
Payments are corrected the normal way (a correction), never edited.

Recommendation
Approve. The optional offline sync reviewer is not needed on the
present tests (DL-1588).
```

```
TC-P3M15-05  ·  Offline mode: data kept on the phone
Phase list item: Phase 3 Tier C item 11 (compliance data)
Area: Customer data on staff phones

What changes
With offline mode on, the field person's phone keeps today's own
open jobs (customer name, number if the company shares it, address,
what is needed) in the browser's own storage, and the empty offline
screen in the browser's page cache. Photos taken offline wait on the
phone until sent.

What could go wrong
- The next person on a shared phone sees the last person's
  customers.
- Unsent payments are wiped at sign-out and lost.
How we guard against it
- Sign-out sends what it can, then removes the saved jobs, the
  outcomes and the offline screen. The sign-in screen removes them
  again in every case; a different person signing in removes the
  earlier person's saved jobs first.
- Changes not yet sent are kept, hidden, tagged with their owner, and
  sent only when that same person signs in again; nobody else sees or
  sends them. The next person sees only how many are waiting, so
  someone can tell the desk.
- A refused payment the server has no record of stays on the phone
  for its owner through sign-out.
- Only the person's own open jobs for today, at most 40, exactly what
  the online field screen already shows.

Can it be undone?
Yes: switching offline mode off removes the saved jobs on the next
open.

Recommendation
Approve.
```
