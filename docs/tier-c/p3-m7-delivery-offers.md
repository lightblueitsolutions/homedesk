# Tier C review cards: free delivery, urgent surcharge and late-delivery compensation (Phase 3 step 7)

Cards from the Phase 3 step 7 thread (P3-M3; Phase 3 section 8 and Tier C list item 7). Decisions: DL-1420 to DL-1440. Independent review (23 Nov 2026): 1 blocker and 6 should-fix items; S1 to S6 are fixed and folded in below as "Review fix"; the blocker (points given back when a surcharge comes off) is fixed in this PR and now calls PR 65's give-back directly (DL-1438). Re-review 2 (28 Nov) found B2, a free-delivery voucher with free delivery blocking a voucher removal or a trip cancel; fixed (DL-1440). Tests: 108 database tests (98_delivery_offers: the door and its refusals, the urgent surcharge on single jobs and trips, free delivery locking the fee, the nightly ending alert, late compensation with points, vouchers, approval and auto-give, reads for two companies, direct changes refused), 3 same-moment race checks (races 30 to 32 in scripts/db-race-test.mjs), the catalogue test extended to the new append-only table, and 12 unit and screen tests.

```
TC-P3M7-01  ·  Urgent orders and free delivery: database changes
Phase list item: Phase 3, Tier C item 7 (free delivery, urgent surcharge, compensation)
Area: Database structure

What changes
Each order gets an "Urgent" mark. Every time someone marks an order urgent
or takes the mark off, a new record is written with the surcharge amount at
that moment, who did it, when, and the reason when one is needed. Records
are never changed or deleted; the latest one counts. The Urgent mark on the
order can only be changed through that record, never typed in directly.
A free delivery given to a customer now carries a request number, so a
double tap on Save gives it once.

What could go wrong
- Someone changes the Urgent mark or a surcharge directly, without a record.
- A surcharge from one company is seen by another.
How we guard against it
- Direct changes to the mark and to the records are refused by the database
  (tested as a signed-in Owner).
- Surcharge records are visible only to people who can see the order, in
  the same company (tested for two companies).

Tested
Database tests for the refusals and for what each company sees.

Can it be undone?
Yes. The new records stand on their own and can be ignored if the feature
is switched off.

Recommendation
Approve. Matches Phase 3 section 8.2.
```

```
TC-P3M7-02  ·  The urgent surcharge on the bill
Phase list item: Phase 3, Tier C item 7
Area: Money

What changes
Each workspace can set an urgent surcharge (Settings, Urgent and late
delivery). When an order is marked urgent, that amount is added to its bill
total, and the payment panel shows it as its own line "Urgent surcharge".
The amount is copied at the moment the order is marked, so changing the
setting later does not change orders already marked. On a trip bill each
order's surcharge is added. A cancelled order drops its surcharge.
The order can be marked urgent at first entry (a switch under the payment
choice) or later on the order's page. Urgent orders show a red "Urgent"
badge and go to the top of their column on the board.
Taking the surcharge off needs a reason, and only while the order is open.
Review fix: taking it off needs the right to record money on the order.
Once another order of the same trip is Completed, any change is a money
correction with a reason (DL-1439).
Review fix (DL-1438): if the bill was partly paid with points, taking the
surcharge off gives those points back automatically, and the same amount
can never be refunded as cash.

What could go wrong
- Two people mark the same order urgent at once and the surcharge is added
  twice.
- The surcharge is taken off quietly after the customer was told.
How we guard against it
- Marking urgent waits for any other money change in the branch, and a
  second "Urgent" on an order already urgent changes nothing (race check 31:
  one surcharge of 50, never two).
- Taking it off needs a written reason, kept with who did it.

Tested
Database tests for single orders, trips, cancelled orders and the reason
rule; race check 31; screen tests for the switch and the reason dialog.

Can it be undone?
Yes. Taking the mark off writes a new record; nothing is lost.

Recommendation
Approve.

Try it
Settings, Urgent and late delivery: set 50 for a workspace. Open an order
in that workspace and switch on Urgent. The bill grows by 50.
```

```
TC-P3M7-03  ·  Free delivery stops the delivery fee
Phase list item: Phase 3, Tier C item 7
Area: Money, customers

What changes
On a customer's page, people allowed to manage free delivery can give it
for chosen workspaces, with no end date or until a date, and a reason.
While it is active, a delivery fee cannot be charged on that customer's
orders in those workspaces: the fee switch starts off and is greyed with a
note. A fee already charged stays until someone switches it off. Removing
free delivery needs a reason and keeps the history. A trip is covered when
any of its orders is covered. Seven days before free delivery ends, the
person who gave it and the people in the customer's branch who manage free
delivery (or the Owners) get one notification.
Re-review fix (DL-1440): when a free-delivery voucher comes off a bill
(removed, or its job cancelled) and free delivery covers the order, the
fee stays off. Before, removing the voucher or cancelling one job of such
a trip was refused.

What could go wrong
- Free delivery is given at the same moment a fee is charged, and the
  customer pays the fee anyway.
How we guard against it
- Giving free delivery and charging a fee for the same customer take the
  same lock, so one waits for the other. The fee is then refused (race check
  32).

Tested
Database tests for active, ended and removed free delivery, workspaces it
does not cover, and the nightly alert; race check 32; screen tests; 14
tests with free-delivery vouchers (99_offers_vouchers).

Can it be undone?
Yes. Free delivery can be removed with a reason, and the fee charged again.

Recommendation
Approve. Matches Phase 3 section 8.1.
```

```
TC-P3M7-04  ·  Compensation for late deliveries
Phase list item: Phase 3, Tier C item 7
Area: Loyalty, money

What changes
Each workspace sets a promised time after Dispatched (default 120 minutes)
and what a late customer gets: nothing, points or a voucher. When an order
is completed later than promised, a compensation is suggested. If approval
is needed, the branch's approvers are notified and see Approve or Decline on
the order's page; declining needs a reason. Without approval it is given at
once. Points are added to the customer's points balance and expire like
earned points. Points are only given while loyalty points are switched on;
review fix: a waiting points compensation cannot be approved after points
are switched off (it can still be declined).
A voucher compensation is recorded and shown; issuing the voucher code
itself comes with the vouchers step. Orders never dispatched, cancelled or
still waiting for a number get nothing.

What could go wrong
- Two approvers press Approve at once and the customer gets points twice.
- Compensation is given for an order that was not really late.
How we guard against it
- The second approval waits, then is refused as already decided; one batch
  of points (race check 30).
- Late minutes are worked out by the database from the dispatched and
  completed times, never typed.

Tested
Database tests for points, vouchers, approval, decline, auto-give, loyalty
off, on-time orders and orders never dispatched; race check 30.

Can it be undone?
A suggested compensation can be declined. Points already given are
corrected through the points step's correction, never edited.

Recommendation
Approve. Matches Phase 3 section 8.3.
```

```
TC-P3M7-05  ·  Who may do what
Phase list item: Phase 3, Tier C item 7
Area: Permissions

What changes
- Mark urgent: people who can record money on the order, or make first
  entries in its branch. Review fix: taking a surcharge off needs the right
  to record money on the order; after another order of the trip is
  Completed, only money corrections.
- Give or remove free delivery: "Manage free delivery" (customers).
- Approve or decline compensation: "Approve compensation" (loyalty), in a
  branch they can see.
- Change the settings: "Manage loyalty settings"; only they open the page.
Every action is checked by the server and again by the database.

What could go wrong
- A driver or someone from another branch approves compensation.
How we guard against it
- The database refuses (tested for each permission and for another company).

Tested
Database tests for each refusal.

Can it be undone?
Yes. Permissions are set per role.

Recommendation
Approve.
```

```
TC-P3M7-06  ·  The money total now includes the surcharge
Phase list item: Phase 3, Tier C item 7
Area: Money (shared rule)

What changes
The one rule that adds up a bill (invoice, delivery fee) now also adds the
urgent surcharge. Nothing else in it changed. Every screen and check that
uses the bill total (payments, Pay Later, "collect and complete") sees the
surcharge.

What could go wrong
- Another piece of work changes the same rule and one change is lost when
  both are merged.
How we guard against it
- Checked every open branch on 23 Nov: none changes this rule. The decision log
  (DL-1436) asks any later change to keep the surcharge line.

Tested
The full database suite passes with the change.

Can it be undone?
Yes, by putting back the previous rule.

Recommendation
Approve.
```
