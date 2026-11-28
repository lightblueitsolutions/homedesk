# Tier C review cards: complaints, redo visits and escalation (Phase 3 step 10)

Cards TC-P3M10-01 to 06 from the Phase 3 step 10 thread (Phase 3 section 10, milestone P3-M4). Decisions: DL-946 to DL-955. Tests: 145 database tests (98_p3_complaints: the doors, two-company separation, permissions, status flow, history, escalation, redo visits, money rules), 11 screen and rule tests. Ibrahim's order of 23 Nov 2026 (merge everything, do not wait) approves these cards; the merge thread records that in docs/approvals.

```
TC-P3M10-01  ·  Complaint doors and permissions
Phase list item: Phase 3, item 10 (complaints)
Area: Permissions, database doors, company separation

What changes
New database doors let people with "Manage complaints" make, assign,
move and note complaints in their branch, and read the list and
history. A person a complaint is assigned to can read it. All writes
go through one server-only door; the tables allow reading only.

What could go wrong
- One company reads or changes another company's complaints.
- Someone without the permission changes a complaint, or a person
  from another branch does.
- A double click makes two complaints.
How we guard against it
- Every table row carries the company and row level security; tests
  run with two companies and show none leaks. Tested.
- Each door re-checks the permission and branch in the database, not
  only on the screen. Field staff are refused. Tested.
- A one-time request key returns the first complaint on a repeat.
  Tested.

Can it be undone?
Yes. Complaints are never deleted; a wrong one is closed with a note.

Recommendation
Approve.
```

```
TC-P3M10-02  ·  Escalation of unsolved complaints
Phase list item: Phase 3, item 10 (escalation)
Area: Scheduled job, notifications

What changes
A job run every five minutes alerts the branch managers once when a
complaint is still open after the company's manager hours, and the
Owner once after the Owner hours. The Owner or a person with "Manage
settings" sets the hours (1 to 720; Owner step not before manager step).

What could go wrong
- The same alert is sent again every five minutes.
- A resolved complaint is still passed up.
- Alerts go to people outside the branch or company.
How we guard against it
- Each step is stamped on the complaint and written to its history, so
  it happens once; running it again changes nothing. Tested.
- Only open, in progress and reopened complaints are passed up. Tested.
- Recipients are the branch's managers and the company's Owner only.
  Tested.

Can it be undone?
Yes. An alert cannot be taken back, but the hours can be changed.

Recommendation
Approve.
```

```
TC-P3M10-03  ·  Redo visits earn no incentive by default
Phase list item: Phase 3, item 10 (redo visits, incentive rule)
Area: Money (earnings)

What changes
A redo visit is a job linked to a completed one. While the company
switch "Redo jobs earn incentives" is Off (the default), no new
incentive line is made for it, and it does not count towards anyone's
"jobs this month" or "sales this month" tier, in the real run or in
the incentive calculator's preview. Everything else in the calculation
is unchanged (the Phase 1 function is renamed and wrapped).

What could go wrong
- A normal job stops earning its incentive.
- A redo visit earns, or lifts a tier, when the company did not choose it.
- Switching the setting takes back incentive already earned or paid.
How we guard against it
- The wrapper only stops jobs that have a redo link; a normal job
  still earns its line. Tested.
- With the switch Off a redo visit makes no line and does not raise
  the tier count. Tested.
- A line made while the switch was On stays, even settled, and no
  correction is written when the switch goes Off. Tested.

Can it be undone?
Yes. Switch it back; the next change to a job recalculates it.
Note: turning the switch On or Off in the middle of a month can change
the tier of normal jobs that are recalculated afterwards, because the
month's count changes. That is how Phase 1 tiers already work.

Recommendation
Approve.
```

```
TC-P3M10-04  ·  Redo visits need no invoice by default
Phase list item: Phase 3, item 10 (redo visits, invoice rule)
Area: Money (invoices, completion)

What changes
"Invoice missing" no longer stops a redo visit being Completed unless
the company switch "Redo visits need an invoice" is On. The check is
the Phase 1 rule with one added condition.

What could go wrong
- A normal job can be completed with no invoice.
- A redo visit is completed with money still owed.
How we guard against it
- Only jobs with a redo link are exempt; a normal job still shows
  invoice missing. Tested.
- Payment must still balance before Completed. Tested.

Can it be undone?
Yes. Switch it On.

Recommendation
Approve.
```

```
TC-P3M10-05  ·  Only the Owner changes the redo money switches
Phase list item: Phase 3, item 10 (redo settings)
Area: Permissions, money settings

What changes
The three redo switches (incentive, invoice, driver pay) live in the company's escalation settings.
Only the Owner may change them; the screen shows them read-only to
others and the server and database refuse anyone else.

What could go wrong
- A receptionist or manager turns on redo incentives.
- A changed switch rewrites past money.
How we guard against it
- The database door checks "is the Owner" for these two fields. Tested.
- Each change is written to the activity log. Tested.

Can it be undone?
Yes. The Owner changes it back.

Recommendation
Approve.
```

```
TC-P3M10-06  ·  Driver pay for redo trips: the company chooses
Phase list item: Phase 3, item 10 (redo visits, driver pay; Ibrahim, 23 Nov)
Area: Money (driver pay)

What changes
A new Owner-only switch "Pay drivers for redo trips", On by default.
Off: the Phase 2 function that makes a driver's payout line at
dispatch makes none for a redo visit. The Phase 2 function is renamed
and wrapped, not copied. On: nothing changes.

What could go wrong
- A normal trip loses its driver pay line.
- Switching it Off takes back a line already made.
- Someone other than the Owner changes it.
How we guard against it
- Only jobs with a redo link are affected; a normal job still goes
  straight to the original. Tested.
- The switch only decides whether a new line is made. Tested.
- The database refuses anyone but the Owner (owner_only). Tested.

Can it be undone?
Yes. The Owner switches it back On; the next dispatch change makes
the line.

Recommendation
Approve.
```
