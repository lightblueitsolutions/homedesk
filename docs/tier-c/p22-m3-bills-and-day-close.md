# Tier C review cards: bills, tips and the day-end close (P22-M3)

Rules asked for by Ibrahim on 26 Dec 2026, in plain words in docs/bills-and-day-close.md. Decisions DL-5701 to DL-5735.
Migrations 20261230000100_m3_bills.sql, 20261230000200_m3_day_close.sql, 20261230900100_m3_bill_photos.sql, 20261230900200_m3_settlement_lock.sql. They add tables
and columns and rewrite functions; no existing row is changed or removed.
Tests: 99_m3_bills (419), 99_m3_day_close (72), 99_m3_bill_photos (56), tests/acceptance/bills-and-close.spec.ts.

```
TC-P22M3-01  ·  Who enters the bill
Area: orders, dispatch, collect window (DL-5701, DL-5702)

What changes
Product delivery: the office enters the bill before the order leaves. Without
a bill or "No invoice" it stays. The driver sees the bill and cannot change it,
nor the delivery fee or an urgent surcharge.
Service: the person who did the work enters it before completing, and may
correct only their own entry, only until the order is completed.

What could go wrong
- Orders wait at the desk because nobody typed the bill.
- An order that was already out is stuck.
- A driver finds another way to change the bill.
How we guard against it
- "No invoice" with a reason lets an order leave without a bill.
- Orders already out keep going; the office can still enter their bill.
- The database refuses a driver's bill on every route, not only the screen.

Can it be undone?
Yes. Removing the dispatch rule lets orders leave as before; bills stay.

Recommendation
Approve.
```

```
TC-P22M3-02  ·  Customer pays less, late payments, money to give back
Area: payments (DL-5704 to DL-5708)

What changes
The bill is never lowered at the door. The driver types a reason, the order is
completed and the rest stays on "Balance due" until the office records it.
A cancelled order that holds money, or an advance above the bill, stays on "Money to give back" until the
refund is recorded. Only the office records a refund, and never in cash for what
is still owed on Pay Later. An advance can be taken while the request is entered.

What could go wrong
- A driver says "paid less" and keeps the difference.
- A driver takes money and records that they gave it back.
- A balance is forgotten.
How we guard against it
- The name, amount and reason are kept and cannot be changed. The office
  should call customers on the list: a typed reason is not proof.
- The database refuses a refund from anyone but the office.
- The balance stays on the page and in the day-end close until it is paid.

Can it be undone?
Yes. Records made stay, as all money records do.

Recommendation
Approve.
```

```
TC-P22M3-03  ·  Driver pay follows a later bill
Area: driver pay (DL-5703)

What changes
Pay that depends on the bill or the delivery fee is worked out again when
either changes, while it is still "Calculated" and nobody typed an amount.

What could go wrong
- Pay that was approved or paid moves.
How we guard against it
- Approved and settled lines never move (tested). The earlier figure is kept.

Can it be undone?
Yes. Lines already worked out keep their figure and history.

Recommendation
Approve.
```

```
TC-P22M3-04  ·  The day-end close
Area: day close, cash handover, notifications (DL-5721 to DL-5726)

What changes
Seven groups are confirmed one by one, or marked with what differs. Unfinished
orders are kept with the close. Everyone still holding company cash gets a
notice with all they hold; it stays until the desk has the cash. Managers and the Owner get one
line per close. They and those who may close get one alert if a day is not
closed by the set time.

What could go wrong
- The day is closed on figures that changed a moment ago.
- Someone confirms their own cash.
- A tip is counted as a sale.
How we guard against it
- The figures seen are checked again in the same save; if one moved, the
  close is refused.
- Nobody can receive their own cash (tested).
- One test proves that the order, cash pages, close and overview agree to
  the rupee, with tips apart.

Can it be undone?
A closed day never changes; corrections belong to the next day. The new page
can be replaced by the old one; the closes made stay.

Recommendation
Approve.
```

```
TC-P22M3-05  ·  Photos of the bill
Area: storage, order page (DL-5730 to DL-5735)

What changes
Up to 5 photos or PDF files of the bill on an order. A check that compares the
photo with the typed amount is built but switched off for every company and
shown on no screen.

What could go wrong
- Someone who may not see the order's money opens a bill photo.
- A wrong answer of the check stops an order.
How we guard against it
- The storage rule asks for the order's money permission (tested for each
  role and for the other company).
- The check never stops, pays or closes anything.

Can it be undone?
Yes. Photos stay on record; the switch keeps the check off.

Later (DL-5741): the switch is now in Settings > Orders for the Super Admin,
still off for every company at the start.

Recommendation
Approve.
```

```
TC-P22M3-06  ·  Pay Later is followed order by order
Area: cancelling, payment corrections, refunds (DL-5708, DL-5709)

What changes
Money that comes in, and a write-off by the Owner, go to the customer's oldest
order. Cancelling an order takes off only what is still owed for that order.
What was paid for it goes back as money; until now it was set against what the
customer owes for another order. What was written off goes back in no way.

What could go wrong
- A customer who owes for a second order gets cash back for a cancelled first
  one, and still owes for the second.
- An amount is counted twice, or lost.
How we guard against it
- The office records every refund, and sees what the customer still owes.
- Tests follow several orders, shared trip bills and merged customers. In runs
  of random steps the orders always added up to the account.

Can it be undone?
Yes. The older rule can be put back; entries already made stay.

Recommendation
Approve.
```

```
TC-P22M3-07  ·  Two corrections of one Pay Later payment at once
Area: payment corrections (DL-5710)

What changes
When two people correct the same received Pay Later payment in the same moment,
the second waits for the first. If too little is left, the second is refused.

What could go wrong
- The second person sees a refusal they did not expect.
How we guard against it
- The message says that more is taken back than is left of this payment.
- A test with two connections failed before the change and passes after it.

Can it be undone?
Yes. Only the order inside one function changes.

Recommendation
Approve.
```

```
TC-P22M3-08  ·  Late orders are found faster
Area: delay alerts, the search for late orders (DL-5742)

What changes
Each location's opening hours and each order's clock start are worked out once
per search, not again for every late order. The rule for "late" stays the same.

What could go wrong
- An order is no longer found late, or is found late too early.
How we guard against it
- Old and new gave the same orders at seven different moments, with 20,000
  orders and different limits per workspace.
- The tests of delay alerts pass unchanged, and a new one counts the work done.

Can it be undone?
Yes. The older text of one function can be put back; no stored row changes.

Recommendation
Approve.
```

```
TC-P22M3-09  ·  The Pay Later list opens faster
Area: Pay Later, reading only (DL-5743)

What changes
The database keeps one plan for following a customer's account, and no longer
works it out again for each customer. It looks up what an entry corrects one
entry at a time. The rule and every amount stay the same.

What could go wrong
- An amount or date in the list differs from before.
- Another money page gets slower.
How we guard against it
- 20,002 lines of 5,001 accounts were equal to the rupee, before and after, and
  so were three sets of about 5,900 random entries with every kind of correction.
- A fresh reader found no way for an amount to change and no new way to see one.
  The reader found a rare mix of data where it stayed slow; that is repaired.
- "Balance due" and the day-end close were measured before and after: the same.
- The tests of Pay Later pass unchanged.

Can it be undone?
Yes. The text of one function; no stored row changes.

Recommendation
Approve.
```

```
TC-P22M3-10  ·  The cash tile and the cash page open faster
Area: Money, cash held by each person, reading only (DL-5748)

What changes
The database looks up each person's newest cash payment instead of sorting
every cash payment of the company. The rule for where a person stands, who may
see it and every amount stay the same.

What could go wrong
- A person's cash shows at another location than before.
How we guard against it
- Old and new gave the same answer, for the company and for each location, with
  26,600 cash payments. Money given back and corrections have their own tests.
- The tests of the cash page pass unchanged, and a new one counts the work done.

Can it be undone?
Yes. The text of one function; no stored row changes.

Recommendation
Approve.
```

```
TC-P22M3-11  ·  The morning briefing is counted faster
Area: Home, morning briefing, reading only (DL-5749)

What changes
Yesterday's cancelled orders are found by their time first, instead of going
through every cancelled order there ever was. The counts stay the same.

What could go wrong
- A cancelled order is missed or counted twice.
How we guard against it
- Old and new gave the same counts for every location on 34 days across 400
  days of orders.
- The tests of the briefing pass unchanged, and a new one counts the work done.

Can it be undone?
Yes. The text of one function; no stored row changes.

Recommendation
Approve.
```

```
TC-P22M3-12  ·  More tests for the money rules
Area: tests only

What changes
Nothing in the product. About 340 new checks of the database's money rules: the
same save sent twice, a handover called off, what each guard refuses. The share
of money code that the tests run goes from 90 to 97 of 100 statements. One old
test of the minute run failed only between 7:59 and 8:00 in the morning, when
the demo company's briefing went out; its company now has the briefing off.

What could go wrong
- A test asks for something the rules do not say.
How we guard against it
- Rules were taken out one by one on a copy: the tests noticed. Where they did
  not, a second rule behind it gives the same refusal.

Can it be undone?
Yes. Tests only.

Recommendation
Approve.
```

```
TC-P22M3-13  ·  The limit on the code of a page becomes stricter
Area: the automatic checks (DL-5751)

What changes
Every pull request is stopped when a page loads more code than a limit. The
limit goes from 430 to 330 KB, because the heaviest page is now 318 KB and was
397. Nothing in the product changes with it.

What could go wrong
- A later change that adds code to the order page is stopped.
How we guard against it
- That is what the limit is for. It is set above today's heaviest page.

Can it be undone?
Yes. One number.

Recommendation
Approve.
```

```
TC-P22M3-14  ·  Home and the frame of every page are read in two trips
Area: reading only: the left menu, the top bar, Home (DL-5752)

What changes
Every page asked the database about 13 small questions for its menu and top bar,
and Home about 20 more. Two new functions answer them together. Home makes 7
trips to the database instead of 37.

What could go wrong
- Someone sees a number, an order or a location that they did not see before.
- A number on Home or in the menu is different.
How we guard against it
- The functions run as the person who is signed in, so every table keeps its own
  rules about who may read which row. No table and no right changes.
- A test asks every old question and compares it with the new answer, part by
  part: 10 people of two companies, every role, every location, and one person
  after every right was taken away. All are the same.
- No id of the other company is in anyone's answer.
- The cards of the boards come from one text for one and for several workspaces.
  Old and new gave the same cards for every person, location and workspace of a
  company with 100,000 orders.

Can it be undone?
Yes. The pages can go back to the single questions; no stored row changes.

Recommendation
Approve.
```
