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
