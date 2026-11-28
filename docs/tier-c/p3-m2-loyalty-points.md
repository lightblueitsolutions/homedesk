# Tier C review cards: Loyalty points (Phase 3 step 3)

Cards from the Phase 3 loyalty thread (P3-M2; Phase 3 section 4 and Tier C list item 3). Decisions: DL-927 to DL-940, DL-1030 to DL-1036 (the fixes after the independent review). Tests: 136 database tests and 2 two-at-once checks for points (97_points: settings and the payment mode, earning at Completed, no earning when off or pending, using points with a checked code, the no-SMS manager route, nearest expiry first, a repeated tap spends once, giving back, cancelling, a cancelled job's advance as points, Pay Later write-off, corrections, nightly expiry, reads for each role and for another company), the payment-mode and Pay Later tests updated, and 18 unit and screen tests.

```
TC-P3M2-01  ·  Loyalty settings and the Loyalty Points payment mode
Phase list item: Phase 3, Tier C item 3; section 4.1
Area: Money (a payment mode), settings

What changes
The Owner (or "Manage loyalty settings") switches loyalty on and sets
the earn percentage, workspaces that do not earn, earning on Pay
Later, expiry and the minimum to use. The Loyalty Points payment
mode switches on and off with loyalty.

What could go wrong
- Staff take a "points" payment that does not take points from the
  customer, so the bill is paid with nothing.
- The mode is switched on by hand while loyalty is off.
How we guard against it
- An ordinary payment in Loyalty Points is refused in the database.
  Only "Use points" writes it, and every points line must have
  point entries for exactly its amount, checked when saved. Tested.
- The mode follows the loyalty switch only. Tested.

Can it be undone?
Yes: switch loyalty off. Points already earned stay.

Recommendation
Approve.
```

```
TC-P3M2-02  ·  Earning points at Completed
Phase list item: Phase 3, Tier C item 3; section 4.2 Earning
Area: Points balance

What changes
A Completed job adds a batch of points: the company's percentage of
its invoice amount (less any part paid in points), expiring after the
company's months or never.

What could go wrong
- A job earns twice.
- Points are earned on a pending number or a switched-off workspace.
- The invoice is cut after Completed and the cut refunded, but the
  customer keeps the points earned on it.
How we guard against it
- One earn batch per job, enforced by the database. Tested.
- No earning when loyalty is off, the workspace does not earn, the
  number is pending, or Pay Later earning is off. Tested.
- The batch keeps the sale it was earned on. A cut of the invoice
  after Completed takes back the same share of the points (DL-1035).
  Tested: 100,000 earns 1,000; cut by 99,900 and refunded, 1 point
  stays. An increase earns nothing more.

Can it be undone?
Yes: a points correction with a reason.

Recommendation
Approve.
```

```
TC-P3M2-03  ·  Using points with the customer's code
Phase list item: Phase 3, Tier C item 3; section 4.2 Spending, OTP
Area: Money, security (customer codes)

What changes
On the job sheet, staff send a 6-digit code to the customer's own
number, type what the customer reads out, and the points become
part of the final payment. When no SMS can be sent (no credits, no
registered text, or the SMS service not set up), the Owner or a
branch manager uses points without a code, and the record says so.

What could go wrong
- Staff use a customer's points without the customer knowing.
- A code is guessed.
- Points pay more than the bill or more than the customer has.
How we guard against it
- The code goes only to the number on the customer's record. A
  wrong try is saved for good before anything else, so 5 wrong tries
  kill the code (shared code rules, TC-P3M1-04). A code works once,
  only for its job and customer. Tested.
- Without SMS only a manager can use points, recorded as such. Tested.
- Never more than the customer has or the bill owes; nearest
  expiry is spent first. A repeated tap, even two arriving at the
  same moment, spends once, and no points line can ever take points
  twice (DL-1030). Tested, including two connections at once.

Can it be undone?
Yes: "Give points back" on the points line.

Recommendation
Approve.
```

```
TC-P3M2-04  ·  Giving points back, cancelling and advance points
Phase list item: Phase 3, Tier C item 3; section 4.2 Reversal and
Advance points
Area: Money, points balance

What changes
"Give points back" takes back part of a points payment and returns
the points as a new batch. A cancelled job gives back every point it
was paid with. On a cancelled job with an advance, staff who record
payments can give the money advance back as points that never
expire, instead of cash. When an invoice correction or a lower
delivery fee leaves a bill paid above its total, points paid on it go
back to the customer first.

What could go wrong
- Points come back more than once, or more than were paid.
- An advance is given back as both cash and points.
- Points are turned into cash, or into points that never expire.
How we guard against it
- Never more than is left of the points line; each give-back is one
  record. Tested.
- Advance points only on a cancelled job and only for money paid
  (DL-1034); never more than was paid above the bill. Tested.
- A bill paid partly with points refunds only what was paid above it
  in money; the points go back as points first (DL-1031). Tested.

Can it be undone?
Yes: a points correction with a reason. Records are never deleted.

Recommendation
Approve. Note for Ibrahim: the spec says cancelling a Completed job
reverses its points, but HomeDesk never lets a Completed job be
cancelled (DL-932).
```

```
TC-P3M2-05  ·  Pay Later write-off and nightly expiry
Phase list item: Phase 3, Tier C item 3; section 4.2 Reversal, Expiry
Area: Points balance

What changes
A Pay Later write-off takes back the points that the written-off sales
earned, newest batch first, at the rate they were earned (DL-1033). Every night at 01:10 India time, batches
past their expiry date expire.

What could go wrong
- A write-off takes back more points than were earned.
- Points that never expire are expired.
How we guard against it
- Never more than the Pay Later batches earned, even after the Owner
  changes the percentage; if already spent the balance shows below
  zero in red, and that debt counts against spending until it is
  repaid, whatever its expiry date (DL-1032). Tested.
- A bill paid partly in cash loses only the Pay Later part's points:
  2,000 paid half and half earns 20, writing off the 1,000 takes
  back 10 (DL-1033). Tested.
- Batches without an expiry date are skipped; a batch expires once.
  Tested.

Can it be undone?
Yes: a points correction with a reason.

Recommendation
Approve.
```

```
TC-P3M2-06  ·  Corrections by hand and who sees points
Phase list item: Phase 3, Tier C item 3; section 16a
Area: Permissions, points balance

What changes
"Manage loyalty settings" adds or takes away points with a reason.
Customer 360 shows the balance, batches, points expiring in 7 days
(with a WhatsApp reminder) and the list of movements.

What could go wrong
- Someone adds points to a friend without a trace.
- Field staff read every customer's points.
How we guard against it
- Only "Manage loyalty settings", always with a reason, recorded in
  the activity log. Tested.
- Only staff who see every customer, use points with full scope,
  sell memberships or manage loyalty read the list; another company
  reads nothing. Tested.

Can it be undone?
Yes: an opposite correction. Records are never deleted.

Recommendation
Approve.
```
