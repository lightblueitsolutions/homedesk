# Tier C review cards: complaints, redo visits and escalation (Phase 3 step 10)

Cards from the Phase 3 step 10 thread (Phase 3 section 10, milestone P3-M4). Decisions: DL-946 to DL-955. Tests: 131 database tests (98_p3_complaints: the doors, two-company separation, permissions, status flow, history, escalation, redo visits, money rules), 11 screen and rule tests. Ibrahim's order of 23 Nov 2026 (merge everything, do not wait) approves these cards; the merge thread records that in docs/approvals.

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
A redo visit is a job linked to a completed one. The incentive
calculation now says "does not apply" for a redo visit unless the
company switch "Pay the incentive on redo visits" is On. Everything
else in the calculation is unchanged (the Phase 1 function is
renamed and wrapped, not copied). Driver pay is NOT changed.

What could go wrong
- A normal job stops earning its incentive.
- A redo visit earns an incentive when the company did not choose it.
- Switching the setting rewrites lines that were already paid.
How we guard against it
- The wrapper only stops jobs that have a redo link; a normal job
  still earns its line. Tested.
- The default is Off; the next calculation of an open redo line takes
  it back, approved lines are not touched. Tested.
- The switch changes nothing already made. Tested.

Can it be undone?
Yes. Switch it back; the next change to a job recalculates it.

Recommendation
Approve. Question for Ibrahim: should a redo trip also pay no driver
pay? Today driver pay is unchanged (DL-950).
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
The two redo switches live in the company's escalation settings.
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
