# Tier C review cards: order and customer pages (P22-M4)

Decisions DL-5900 to DL-5999. No existing record is changed or removed. Each database change can be
undone by a new migration that puts the old function back.

```
TC-P22M4-01  ·  The order page tells the whole story
Area: orders (migration 20270101000200, DL-5901 to DL-5907)

What changes
1. Everyone who may see an order can read and write staff notes on it,
   at the desk and on the phone. The customer never sees them.
2. The history shows old and new values. Payment lines show only to
   people who may see the order's money.
3. The customer's flags show at the desk and to the driver.
4. A wrong photo can be taken off an order, with a reason: by the person
   who added it while the order is open; after that by the branch
   manager as long as they may correct the order, and by the Super
   Admin at any time.
5. Keeping an order for later for "Other" needs words.
6. For an outside driver the message leaves out live tracking, and says
   "Do not pay the driver any extra charge" when no delivery fee is on
   the order.

What could go wrong
Staff write something private in a note that a driver on the same order
reads. A manager removes a photo that is needed later: it stays in the
recycle bin list until the company's clean-up rule deletes it.

Recommendation: Approve.
```

```
TC-P22M4-02  ·  A trip goes out as one
Area: orders (migration 20270101000300, DL-5910 to DL-5912)

What changes
1. One dispatch sends out every order of a trip, with one person and one
   vehicle.
2. If one order cannot leave yet, none of them moves, and the screen
   names that order.
3. A trip has its own page with its orders and one total. The total
   shows only to people who may see the bill.

What could go wrong
One order that is not ready holds back the others of the same trip,
until it is filled in, put on hold or cancelled.

Recommendation: Approve.
```

```
TC-P22M4-03  ·  The person in charge of a child location
Area: permissions (migration 20270101000700, DL-5922)

What changes
Two switches on a child location were saved and did nothing.
1. "Approve cancellations" on: its person in charge approves
   cancellations of that location only, and is told when one waits.
2. "Edit completed jobs" on: they correct finished orders of that
   location only, inside the same number of days as a branch manager.
3. Nobody approves a cancellation they asked for themselves.
4. The person must work at that location and may see its orders.

What could go wrong
A company switched these on long ago without effect. They start working
the day this goes live. The locations that have them on are listed
before that day.

Recommendation: Approve.
```

```
TC-P22M4-04  ·  One front desk for every location
Area: permissions (migration 20270101000800, DL-5923, DL-5924)

What changes
1. With the switch on, everyone who may view the front-desk queue sees
   and handles the orders of every location, except locations that are
   closed to them. The staff page has a switch to close one.
2. Money, staff pay, ratings, leads and follow-up calls, approving
   cancellations, correcting finished orders, complaints, reports and
   the recycle bin stay with their own locations.
3. Who takes an order for another location says how it is paid, and does
   not see its bill afterwards.
4. Who may approve verifications may do so for those orders too.

What could go wrong
Desk staff see customers of other locations. That is the purpose of the
switch. It is off unless the Super Admin turns it on. A company that
turned it on long ago without effect will notice it the day this goes
live; those are listed before that day.

Recommendation: Approve.
```

```
TC-P22M4-05  ·  Workspace rules can be set
Area: staff pay (migration 20270101000600, DL-5920, DL-5921)

What changes
The Super Admin sets for each workspace: proof of delivery, one person
or several on an order, a lead worker with their percent, and equal or
set shares. A change counts for orders finished after it. The
calculation is the one already in use.

What could go wrong
A wrong percent pays wrong incentives. Incentives still need approval
before they count.

Recommendation: Approve.
```

```
TC-P22M4-06  ·  Outside drivers when an order goes out
Area: permissions and staff pay (migration 20270101001000, DL-5926,
DL-5927)

What changes
1. Whoever may send out an order can add an outside driver there: name,
   mobile, vehicle number. A mobile that is in the list already is not
   added again; the page offers that driver.
2. When an outside driver has no pay profile, the desk enters the pay of
   that order with a reason. Until now no pay could be recorded. It waits
   for approval like any other driver pay.

What could go wrong
A driver is added with a wrong name or number. Whoever manages the list
corrects it there.
A wrong amount is entered. It pays nothing until it is approved.

Recommendation: Approve.
```

```
TC-P22M4-07  ·  Pay off from the Pay Later list
Area: money (screen only, DL-5934)

What changes
Each customer in the Pay Later list who owes money has Record
settlement, for staff who may record payments. It is the window of the
customer's page: it names the customer and the whole amount owed.

What could go wrong
The wrong customer is chosen. The window names the customer and the
amount first, and a payment can be corrected as before.

Recommendation: Approve.
```

```
TC-P22M4-08  ·  Search and pages: who can find and correct what
Area: privacy and sign-in (migrations 20270101000400, 20270101000500
and 20270101001100, DL-5913 to DL-5916, DL-5933)

What changes
1. A customer's page lists the orders this person may open, the payments
   for people with the money right, the ratings, and who changed what.
2. The search at the top finds orders by order number and bill number,
   only those the person may already open.
3. In My profile a person changes their own name and mobile number. A
number that another person of the company has, or that signs somebody in
at another company, is refused. The change is
in the activity log.

What could go wrong
Somebody enters a wrong number and no longer signs in with it. Username
and email still work, and the person who manages staff can correct it.

Recommendation: Approve.
```

```
TC-P22M4-11  ·  Bells of the order pages, in the same migration
Area: database, no money, no permission (DL-5931, DL-5932)

What changes
1. The bell rings in the morning of the day a call-back is due.
2. A person can choose a phone alert for every new order. Off until
   then.

What could go wrong
More bells for the front desk on days with many call-backs.

Recommendation: Approve.
```

```
TC-P22M4-12  ·  A location's place on the map, from a short link or its PIN code
Area: database, driver pay by distance (migration 20270101000900,
DL-5925)

What changes
1. When a location is saved with a short map link, HomeDesk opens the
   link and keeps the exact place. Without a link the place is the
   middle of its PIN code, and the page says so.
2. Driver pay by distance is measured from that place. A location with a
   short link was measured from the middle of its PIN code until now.

What could go wrong
The distance of such a location changes with its next save, and with it
the pay worked out from then on. Pay already approved does not change.

Recommendation: Approve.
```
