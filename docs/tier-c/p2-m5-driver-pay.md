# Tier C review cards: Driver pay (Phase 2 step 4)

Cards from the Phase 2 driver pay thread (Phase 2 section 8, milestone P2-M5). Decisions: DL-760 to DL-775. Tests: 128 database tests (97_driver_pay: the door and direct-write refusals, the rule math including the acceptance figures, profile checks and editing with the activity log, preview equals the real line, only drivers assigned, one line per trip, cancelling one job of a trip, the real stage-move dispatch path, paused profiles, driver change, tips outside the bill and in cash in hand, tips after approval, override, approve, settle, corrections, own pay, reads for every role and two companies), 8 speed checks at 20,000 jobs (98_driver_pay_speed), 4 two-connection race checks (two jobs of a trip dispatched at once make one line; a tip recorded while its line is being approved lands as a correction) and 24 unit and screen tests. Updated after the independent review (B1, B2, S1 to S3, N1 to N4). The whole database suite passes except two clock-dependent checks in 85_money that fail before 7 AM India time on main too (fixed by DL-517 in another thread).

```
TC-P2M5-01  ·  Payout line made at dispatch
Phase list item: Phase 2, item 5 (payout calculation)
Area: Money (driver payouts), jobs (dispatch trigger)

What changes
When a job (or its trip) is first dispatched, or its driver changes,
the database makes one payout line for the driver in the same save:
the driver's active profile's rules applied to the straight-line
distance (branch to farthest stop), the bill's order value and its
delivery fee. The inputs and rules are frozen into the line.

What could go wrong
- Two lines for one trip, or a line per job of a trip.
- A line for someone who is not the driver, or for a paused profile.
- Dispatch fails or slows down because of driver pay.
- A line in another company, or made by another company's person.
How we guard against it
- A unique index allows one payout line per trip (or job) per
  driver; an advisory lock per bill stops two saves racing. Tested.
- Driver = staff driver, else external driver, else a driver-role
  team member; no profile or a paused profile makes no line. Tested.
- Driver pay never refuses a dispatch; the dispatch with its line
  takes under 0.2 s at 20,000 jobs. Tested.
- Every lookup is by the job's own company; the actor is recorded
  only when they belong to that company. Tested.

- A driver change leaves the first driver's line paying in full and
  the company pays two drivers for one trip.
  Guard: that line is flagged and cannot be approved until someone
  sets its amount with a reason (0, or part for a part trip). Tested.
- Two jobs of a trip dispatched at the same moment make two lines.
  Guard: lock per bill and unique index; two-connection race check.

Can it be undone?
A line is never deleted. A wrong line is set to 0 with a reason
while Calculated, or corrected after approval.

Recommendation
Approve.
```

```
TC-P2M5-02  ·  The pay rules and their maths
Phase list item: Phase 2, item 5 (payment profiles)
Area: Money (driver payouts)

What changes
Six optional rule types added together: flat per delivery, minimum
then per km, distance bands, order-value bands (amount or percent),
delivery-fee share, fixed per delivery for full-time drivers. The
preview uses the very same function as a real line.

What could go wrong
- The maths pays more or less than the profile says.
- Bad numbers (negative, huge, wrong field) saved into a rule.
- The preview shows one figure and the line another.
How we guard against it
- 100 for 4 km and 144 for 7 km on "100 up to 5 km, then 22 per km"
  (the acceptance figures), bands, percents and fee shares all
  tested; parts are rounded to 2 decimals and never below 0.
- The database cleans each rule: only that type's fields, numbers
  in range, band ends after starts, at most 30 rules. Tested.
- Preview equals the real line for the same inputs. Tested.

Can it be undone?
Yes. Edit the profile; it applies to deliveries from then on. Old
rules are kept in the activity log.

Recommendation
Approve.
```

```
TC-P2M5-03  ·  Profiles and assigning drivers
Phase list item: Phase 2, item 5
Area: Permissions, driver pay

What changes
The Owner (Manage payment profiles) creates, edits and pauses
profiles. The Owner and branch managers give a driver one profile
from a toggle list; branch managers only drivers of their branches.

What could go wrong
- A non-driver gets a profile (acceptance item).
- A driver ends up on two profiles.
- A branch manager assigns another branch's driver, or edits rules.
How we guard against it
- Refused with "not_a_driver" through the screen and by a direct
  database write (existing table guard). Tested.
- Turning a driver on ends their other assignment first; the
  table allows one active assignment per driver. Tested.
- Branch check through staff_branches and external_driver_branches;
  editing needs Manage payment profiles. Tested.

Can it be undone?
Yes. Turn the driver off or move them.

Recommendation
Approve.
```

```
TC-P2M5-04  ·  Tips: a payment kind outside the bill
Phase list item: Phase 2, item 6 (tips and cash handover)
Area: Money (payments, bill totals, cash in hand)

What changes
"Add tip" on the job page records a payment of kind Tip with a mode
and who has the money. Bill totals (balance, paid, the "paid" check)
now leave tips and their corrections out, as they already left
Pay Later settlements out. Cash tips count in cash in hand. With
tips pass-through on, the bill's tips go onto the current driver's
line while Calculated, else onto a "Tip change" correction line.

What could go wrong
- A tip counted as payment of the bill (job looks paid).
- A tip on Pay Later or loyalty points (no real money).
- A tip lost from cash handover, or counted twice.
- A tip changes an approved or settled line.
- A tip stays on the first driver's line after a driver change, so
  one tip is paid twice.
How we guard against it
- The bill totals function is redefined with the tip kinds left out;
  existing money and Pay Later tests pass unchanged. Tested.
- A trigger refuses Pay Later and points modes for tips. Tested.
- Cash in hand sums all cash-like payments; tested with a tip.
- After approval a correction line is added; approved and settled
  lines never change (existing guard). Tested, also when a tip comes
  in while the line is being approved (race check).
- The bill's tips sit on the current driver's line only; a driver
  change moves them (0 on the old line, or a minus correction once
  approved). Tested: a 50 tip is owed once, not twice.
- Corrections of a tip are also refused in Pay Later or points.

Can it be undone?
A tip is corrected like any payment (append-only).

Recommendation
Approve.
```

```
TC-P2M5-05  ·  Changing a calculated amount (override)
Phase list item: Phase 2, item 5 (override)
Area: Money (driver payouts)

What changes
People who settle driver pay in the branch, and the desk for
external drivers, can change a Calculated line's amount (0 allowed)
with a reason. Logged.

What could go wrong
- An override without a reason, after approval, or on a correction.
- The desk changes a staff driver's pay.
- Someone changes their own pay.
How we guard against it
- Refused: reason_required, payout_not_calculated, correct_original.
  Tested.
- The desk may change only external drivers' lines in branches where
  it dispatches; a staff driver's line is refused. Tested.
- own_payout refused, also for a driver given Settle. Tested.

Can it be undone?
Yes, while Calculated: override again. After that, a correction.

Recommendation
Approve.
```

```
TC-P2M5-06  ·  Approve, settle and correct
Phase list item: Phase 2, item 5 (settle)
Area: Money (driver payouts)

What changes
Calculated, then Approved, then Settled, in bulk from the payouts
screen. Approved or settled pay changes only by a correction line
(more or less, with a reason, once per request key).

What could go wrong
- Someone approves, settles or corrects their own pay.
- A line skips a step or goes back.
- A correction takes back more than was paid, or is saved twice.
How we guard against it
- own_payout refused. Tested.
- Status moves forward only (table guard and action checks). Tested.
- correction_too_large refused; the request key makes a repeat tap
  return the first result. Tested.

Can it be undone?
A correction undoes the money effect; nothing is deleted.

Recommendation
Approve.
```

```
TC-P2M5-07  ·  Who sees driver pay
Phase list item: Phase 2, item 5
Area: Tenant separation, permissions

What changes
New reads: payment profiles, the payouts list (newest 500), a
driver's own pay, and the job page card (tips and lines).

What could go wrong
- One company sees another's lines.
- A receptionist sees staff drivers' pay; field staff see the list.
- A driver sees other drivers' pay.
How we guard against it
- Every read filters by the signed-in person's company, and by
  branches they see. Tested with two companies.
- Payouts list: settle branches, plus external drivers' lines in
  dispatch branches; field staff get nothing. Tested.
- My driver pay shows only the person's own lines; the job card
  shows a driver only their own line. Tested.

Can it be undone?
Yes. Reads change nothing.

Recommendation
Approve.
```

```
TC-P2M5-08  ·  The driver pay door and server actions
Phase list item: Phase 2, item 5
Area: Logins and permissions (server-only door)

What changes
Every driver pay change goes through one server-only database call
(driver_pay_action) that acts as the person's live session and
records the verified visitor address, like the money and earnings
doors. The tables refuse direct writes.

What could go wrong
- A signed-in person calls the door directly from the browser.
- A forged session acts as someone else.
How we guard against it
- The door is granted to the server only (not anon, not signed-in
  users); direct table writes are refused. Tested.
- The session must be live and belong to the person. Tested
  (shared session helper).

Can it be undone?
Yes. Revoke or drop the function.

Recommendation
Approve.
```
