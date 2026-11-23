# Tier C review cards: Delay alerts and open-hours timers

Cards from Phase 2 step 10 (Phase 2 document section 10, and section 3.2 for open hours). The settings table and its read rule came with step 1; the branch calendar came with step 2 (TC-P2M1-51). Decisions: DL-510 to DL-519. Tests: 52 database tests (95_delay_alerts: who may change the settings through the door, the activity log, the open-time cut-off maths, not sent out and not finished across closed hours, the requested day, deferred orders and pending leads, who is alerted and each switch, once only, what is stored, two companies, cash overdue in open hours), a speed test at 20,000 jobs (96_delay_alerts_speed), unit and screen tests for the settings screen, and the settings page in the width, accessibility and tick-box checks.

```
TC-P2M3-50  ·  Delay alert settings: people with "Manage settings" change limits and who is alerted
Phase list item: Phase 2, step 10 (section 10)
Area: Permissions (a new server-only door writing one settings table)

What changes
Settings gets "Delay alerts": per workspace, "Send out within" and
"Finish within" in minutes and three toggles (assigned staff and
driver, branch managers, receptionists). Changes go through one
server-only database door that acts as the signed-in person and
records their verified address. Nobody can write the table directly.

What could go wrong
- Someone without "Manage settings", or another company, changes them.
- The table is written around the door, or another column is changed.
- A limit is set to nonsense (0 minutes, a week).
- A change is not traceable.
How we guard against it
- The screen and the server check the permission; the door checks it
  again; a receptionist and the other company's Owner are refused
  (tested).
- Users have read rights only; even the Owner's direct write is
  refused (tested). The door changes only the five values.
- The database keeps 5 to 1,440 and 5 to 2,880 minutes (tested); the
  screen checks the same before sending. A switch must be on or off.
- Each change is in the activity log with the person and verified
  address (tested).

Can it be undone?
Yes. Values are saved again; the door can be dropped.

Recommendation
Approve.
```

```
TC-P2M3-51  ·  Delay alert run: every minute, bell and push to chosen people, once per job
Phase list item: Phase 2, step 10 (section 10)
Area: Notifications (a scheduled database job)

What changes
Every minute the database finds home services not sent out, or not
finished, within the workspace's limit counted in the branch's opening
hours, and alerts the chosen people once in the bell and by push. Each
alert sent is kept with what the open-time count covered.

What could go wrong
- People are flooded (repeat alerts, or every old job alerts at go-live).
- The wrong people, or another company's people, are alerted.
- Alerts fire at night or on holidays, or for orders booked for later.
- An alert that is due never goes out (a job booked long ahead, a long
  limit at a branch with short hours), or a switched-off workspace alerts.
- The run is slow on a busy company and holds the database.
How we guard against it
- Once per job, kind and start time (tested: a second run sends
  nothing). Only clocks started after go-live count, so old forgotten
  jobs do not alert at once (tested); clocks older than 60 days stop
  being checked (tested).
- Recipients come from the job's own company, branch and assignments,
  active staff only, each by its switch (tested, including two
  companies and every switch off).
- Only open time counts; requested-later orders, deferred orders and
  pending leads are left out (tested).
- A job entered 40 days ahead alerts on its day; a 2,880-minute limit
  at a branch open 4 hours a day alerts on day 12 or 13; switched-off
  workspaces and branches never alert (tested).
- Speed test at 20,000 jobs: finding late jobs about 150 ms.

Can it be undone?
Yes. The scheduled job can be stopped and the functions dropped. Sent
bell messages stay, as for every other alert.

Recommendation
Approve.
```

```
TC-P2M3-52  ·  Cash overdue counts the branch's opening hours instead of clock hours
Phase list item: Phase 2, section 3.2; Phase 1 money (cash in hand)
Area: Money (a read that decides "overdue")

What changes
Cash in hand is overdue after the company's overdue hours (default 12)
of the branch's opening time, not 12 clock hours. Cash taken at 8 PM is
no longer overdue at 8 AM before the branch opens. Amounts, handovers
and screens do not change; only which cash counts as overdue.

What could go wrong
- Overdue cash is hidden (counted too slowly), or shown too early.
- A branch with no hours set never shows overdue.
- Another company's hours affect this company.
How we guard against it
- Tested: a branch open all day shows cash overdue after 12 hours and
  not after 11; a branch open one minute a day does not show 13 clock
  hours as overdue; the amount in hand never changes. The cut-off maths
  is tested over a closed Sunday and a holiday. The Phase 1 money tests
  still pass (one test now looks three days ahead instead of 13 hours,
  DL-517).
- Every branch has hours from step 1 (Monday to Saturday 9 AM to 9 PM by
  default); a branch never open in 400 days shows nothing overdue.
- The cut-off reads only the cash's own branch (row level security).

Can it be undone?
Yes. The Phase 1 read can be put back by a new migration. No money row
is changed by this step.

Recommendation
Approve.
```
