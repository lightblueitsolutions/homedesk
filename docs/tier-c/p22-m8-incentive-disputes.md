# Tier C review cards: incentive disputes and corrections (P22-M8)

Decisions DL-6200 to DL-6214. No existing record is changed or removed: new columns start empty. Each
database change can be undone by a new migration that puts the old function back.

```
TC-P22M8-01  ·  Staff can dispute an incentive
Area: money (migrations 20270104000100 and 000400, DL-6200 to DL-6204,
DL-6214)

What changes
1. A person presses Dispute on their own incentive line, with a
   reason, once per line and before it is paid.
2. The people who may approve that incentive are told. Until they
   decide, the line cannot be approved or paid.
3. They keep the amount, change it or reject the line, always with a
   note. The first amount, the new amount, who and why stay visible
   for ever, and the person is told.
4. Nobody decides their own dispute, the Owner included. If nobody
   else can, it stays open and the screen says that another Owner is
   needed.
5. When the order changes while a dispute is open, the line is worked
   out again as today, the dispute is closed and the person is told.
   They can dispute the new line.
6. Every report, download and the month-end statement shows the amount
   to pay after the decision. A new report lists all disputes.

What could go wrong
An approver can set an amount higher than the rule gives. The amount,
the name and the note are on record, and card 02 stops that person
from also marking it paid.

Recommendation: Approve.
```

```
TC-P22M8-02  ·  A paid incentive is corrected, never edited
Area: money (migration 20270104000100, DL-6205 to DL-6207)

What changes
1. An approver adds a plus or a minus to a paid line, with a reason.
   It joins that person's next payment. Nobody corrects their own pay,
   and not more can be taken back than was paid for that order.
2. A minus that waits is always taken off the next payment, at the
   locations the payer looks after. If it is bigger than the payment,
   the rest waits for the one after. A payment is never below zero.
3. The person sees a waiting minus with its reason on their own page
   before payday.
4. Before "Mark settled" the screen shows for each person what is
   added, taken off and paid. A disputed line is left out and named;
   the rest is paid.
5. Who raises what a person gets cannot also mark it paid: by a higher
   amount, by a plus, by letting an amount to take back go, or by
   correcting who did an order. Only the Owner can do both.
6. An amount to take back that nobody approved yet is named before
   paying and is taken off later.
Points 2 and 5 are rules we added ourselves, because they limit what a
Branch Manager can do alone.

What could go wrong
In a branch where one person does everything, a raised amount waits
until the cashier or the Owner marks it paid.

Recommendation: Approve.
```

```
TC-P22M8-03  ·  Correct who did a finished order
Area: money, permissions (migration 20270104000200, DL-6208)

What changes
1. People who may already edit a finished order can correct who did
   it, with a reason, inside the company's day limit; the Owner at any
   time.
2. Incentives not yet paid follow. Paid ones get a plus or a minus in
   the next payment. Driver pay does not change.
3. Only the Owner can add themselves, and only the Owner can correct
   an order they were on. This is a rule we added ourselves, because
   it limits what a Branch Manager can do alone.

What could go wrong
A person who was paid can find a minus in the next payment. They see
it with its reason and can dispute it.

Recommendation: Approve.
```

```
TC-P22M8-04  ·  The incentive approver is somebody who may approve
Area: permissions (migration 20270104000200, DL-6209)

What changes
The list on the staff page offers only active people whose role allows
approving. The database checks it too. Branch Managers see who the
approver is; only the Owner changes it. Nobody already saved is
changed.

What could go wrong
A person saved earlier with an approver who may not approve keeps that
name until somebody edits it; the page says so. The managers of the
branch can approve in the meantime, as today.

Recommendation: Approve.
```

```
TC-P22M8-05  ·  Incentive for signing up a recurring order
Area: money (migration 20270104000300, DL-6210, DL-6211)

What changes
1. A second kind of incentive rule: for example 50 for the first job of
   a recurring order and 20 for each later one. The Owner types the
   amounts and picks 12 months or as long as the order runs.
2. It goes to the person who signed the customer up, for every
   completed job, and waits for approval like every other incentive.
3. The first job is the first one completed. The first amount is paid
   once for each recurring order.
4. Nothing is paid for a job planned after the recurring order ends,
   also when its date was moved past the end. Jobs already made when a
   recurring order is cancelled are paid if they are still done.
Nothing starts by itself: no such rule exists until the Owner makes one.

What could go wrong
A normal rule on the same workspace still pays the team for the same
job, so one job can bring two incentives, to different people or to
the same person. A recurring order that is cancelled and made again
counts as a new one and pays the first amount again.

Recommendation: Approve.
```

```
TC-P22M8-06  ·  The person who signed the customer up leaves
Area: money, permissions (migration 20270104000300, DL-6212, DL-6213)

What changes
1. Jobs completed before they left are still paid. New jobs of those
   recurring orders pay nobody.
2. Every Owner gets a notice, and the rules page lists these recurring
   orders.
3. Only an Owner can let it go on, once for each recurring order, with
   a reason and a last date: for the person who left, or for somebody
   who works at that location. It counts for jobs completed from that
   moment on and planned up to that date.

What could go wrong
The decision cannot be changed afterwards. A wrong name stays until
the last date typed, or until that person leaves; each line can still be
rejected before it is paid.

Recommendation: Approve.
```
