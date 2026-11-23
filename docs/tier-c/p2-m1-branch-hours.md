# Tier C review cards: Branch hours and holidays

Cards from Phase 2 step 2 (Phase 2 document section 3). The tables, their read rules and the weekday defaults were approved with step 1 (TC-P2M1-01). Decisions: DL-500 to DL-506. Tests: 64 database tests (94_branch_hours: who may change hours, the week and holiday rules, nothing changes on a refusal, two companies through the door and the helpers, the activity log with the verified address, the open-day and open-time maths), 18 unit and screen tests, and a browser acceptance check (the branch manager changes Sunday and a holiday and puts them back; a receptionist sees no editor; first entry warns on a Sunday without blocking). The branch page and first entry were already in the width, accessibility and tick-box checks.

```
TC-P2M1-50  ·  Branch hours: the Owner and branch managers change opening days, times and holidays
Phase list item: Phase 2, step 2 (section 3); Phase 1 login and permissions
Area: Permissions (a new server-only door writing branch hours and holidays)

What changes
The branch page gets "Opening hours" (a toggle per weekday, opening and
closing time) and "Holidays" (date and name, add and remove). Changes
go through one server-only database door that acts as the signed-in
person and records their verified address. Nobody can write the two
tables directly.

What could go wrong
- Someone who should not (a receptionist, a manager of another branch,
  another company) changes a branch's hours or holidays.
- A bad week is saved: no open day, closing before opening.
- A holiday that timers already counted is removed, rewriting history.
- A change is not traceable to the person who made it.
How we guard against it
- Only the Owner or a manager of the branch or its parent branch; the
  page checks, the database checks again. Receptionists, other branch
  managers and the other company's Owner are refused (tested).
- The database refuses six-day weeks, a day given twice, times that are
  not hours and minutes, closing at or before opening, and a week with
  no open day; a refusal changes nothing (tested).
- Holidays only from today to two years ahead; past holidays cannot be
  removed; another branch's or company's holiday is "not found" (tested).
- Every change is in the activity log with the person and verified
  address; a removal logs the date and name before it goes (tested).

Can it be undone?
Yes. Hours are saved again; a removed upcoming holiday is added again.
The door can be dropped; the tables keep their rows.

Recommendation
Approve.
```

```
TC-P2M1-51  ·  Branch calendar: open-day and open-time reads for first entry and later steps
Phase list item: Phase 2, step 2 (section 3.2)
Area: Database reads (no table or policy change)

What changes
Three database reads: is the branch open on a day, the next open day,
and how much open time lies between two moments (company time zone).
First entry shows "The branch is closed on this day. You can still save
the request." on a closed weekday or holiday. Recurring orders (step 4)
will move to the next open day; delay alerts and the cash overdue timer
(step 10) will count open time.

What could go wrong
- One company learns another company's opening days.
- The warning blocks a request, or warns on an open day.
- Open time is counted wrongly around closed days, holidays or the
  company's time zone.
How we guard against it
- The reads run as the signed-in person under the tables' own rules:
  the other company gets nothing (empty), tested both ways.
- The warning only shows text; saving is unchanged (browser check).
- Tested: a whole Monday counts its 12 open hours; Saturday 8 PM to
  Monday 10 AM counts 2 hours around a closed Sunday; a holiday counts
  zero; the next open day skips a Monday holiday.

Can it be undone?
Yes. The reads can be dropped; nothing is stored by them.

Recommendation
Approve.
```
