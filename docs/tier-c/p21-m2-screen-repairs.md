# Tier C review cards: screen repairs (P21-M2)

Decisions DL-5411 to DL-5421. No existing record is changed or removed, except that card 09 fills one
date on the customers of the demo company. Each database change can be undone by a new migration that
puts the old function back.

```
TC-P21M2-01  ·  Day-end close names every order still out
Area: money, app.money_day_checklist (migration 20261228000100, DL-5411)

What changes
The list before closing the day shows every unfinished order that is
out with staff, sent out or started, with the person who has it.
Before, an order that was sent out and not started was missing.

What could go wrong
The list is longer than people are used to. It informs only; the day
can still be closed.

Recommendation: Approve.
```

```
TC-P21M2-02  ·  Cash screens on a phone, refund on a cancelled order
Area: money screens, no database change (DL-5412, DL-5414)

What changes
1. A long overdue sentence wraps instead of pushing the page wider.
2. A cancelled order that was paid in advance shows a Refund button to
   people who may record money, only while money is owed back. Until
   now the order page had no way to record it.

What could go wrong
A refund is recorded by mistake. It is corrected like any other
payment, with a correction entry; nothing is edited or deleted.

Recommendation: Approve.
```

```
TC-P21M2-03  ·  Receive cash from every outside driver who has some
Area: money, public.money_receive_list (migration 20261228000200, DL-5413)

What changes
A driver with no branch switched on, who collected money on this
branch's orders, now appears on Receive cash. A driver with no branch
of their own can also be allowed above the cash limit on the order
page, as dispatch already offers them. A driver who is switched off
for the branch is no longer offered there, unless the order is already
with them (migration 20261228000700).

What could go wrong
A driver who has taken money at two branches shows at both, with all
the cash they still hold. The branch that receives it gets it in its
own cash. Branch drivers already work this way. Who may open the list
and receive cash is the same as before.

Recommendation: Approve.
```

```
TC-P21M2-04  ·  Tracking page shows the branch's time
Area: public page, public.tracking_page (migration 20261228000300, DL-5415)

What changes
"Last updated" is printed on the branch's clock, not on the clock of
the phone that opened the page. The page now also receives the
branch's time zone and 12 or 24 hour choice. Nothing about the
customer or the driver is added.

What could go wrong
A customer in another country reads the branch's time, not their own.

Recommendation: Approve.
```

```
TC-P21M2-05  ·  New customers belong to a branch
Area: customers (migration 20261228000400, DL-5417)

What changes
A customer made by a new order, a booking or the file import gets
that branch as preferred branch, so the list filtered by branch shows
them. The import asks for the branch when there is a choice.

What could go wrong
A wrong branch is picked at import. It can be changed on the
customer. Customers saved before this change stay without a branch.

Recommendation: Approve.
```

```
TC-P21M2-06  ·  Edit request on the order page
Area: orders (migration 20261228000500, DL-5419)

What changes
1. People who may already edit an order can change what is needed, the
   day (today or up to 14 days ahead), the time window and the address
   on the order page. The day and time of a booked slot still change
   on the Appointment card. A completed order keeps its day.
2. When a mobile number added later belongs to a customer who is
   already there, the address typed on the order stays with the order
   and is saved with that customer. Until now it was lost.
3. An order that moves to another address no longer sends the driver
   to the map link of the old one, and a location link already sent to
   the customer for the old address stops working. An order that had
   no address yet keeps the map link the customer gave, unless the
   new address is typed with a link of its own.
4. Typing the same address again keeps its map point. A landmark or
   name it did not have is added to the saved address. Another
   landmark counts as another address. For any other address the
   window says that the old map link and exact point do not go along.
5. When somebody else changed the same part after the window was
   opened, the save is refused and says so. Nothing is overwritten.
6. The driver's map button uses the customer's map link before the
   middle of a pin code area.
7. A customer who shares the location at the very moment staff save
   the same order is no longer refused. When staff send a new location
   link first, only the new link works, as before.
8. Lists of saved addresses, here and in New entry, also show the
   landmark and the name (Home, Work or your own word), so two doors
   at one address can be told apart.

What could go wrong
- The address is changed while the driver is on the way. The driver's
  page shows the new address; the office should also call.
- In a trip only the opened order gets the new address. If the
  location link was sent from that order, it stops for the whole
  trip; staff send a new one.
- An added landmark or name shows on every order to that saved
  address. A driver who has the order can add it too.
- The new address is not checked against the pin codes you serve.
  Only New entry does that.
- A number typed wrongly gives the address to another customer. The
  same is true today for the order itself.
- If the address was deleted before the number is added, the order has
  no address and no map link afterwards. The order page says so, and
  staff add it. A very old address without any postal code does not go
  along either; there the order keeps its map link, and the address
  that staff then type gets that link too.
- Typing the same address again with "Work" instead of "Home" does
  not change the name. That is done on the customer's page. A name in
  your own words that differs is saved as another address.

Recommendation: Approve.
```

```
TC-P21M2-07  ·  Two texts on access screens
Area: sign-in pages and company settings, no database change
(DL-5416, DL-5418)

What changes
1. "Built by LIGHT BLUE IT SOLUTIONS" stands in small type under every
   sign-in page.
2. A company that has used all the branches of its plan reads that
   limit and its number, instead of a general refusal.

What could go wrong
Nothing in how sign-in or the limit works is changed.

Recommendation: Approve.
```

```
TC-P21M2-08  ·  Clean-up screen: words agree with their numbers
Area: retention screen, text only (DL-5406)

What changes
The two sentences read "1 photo" and "2 photos". What is cleaned up
and when does not change.

Recommendation: Approve.
```

```
TC-P21M2-09  ·  Demo company: "Last order" is filled
Area: demo data (migration 20261228000600, DL-5420)

What changes
Each night, after the demo company gets its new orders, its customers
get the date of their newest order. Until now the column was empty.

What could go wrong
This changes existing customer rows, of the demo company only. No real
company is touched. It goes live only once a backup is proven.

Recommendation: Approve.
```

```
TC-P21M2-10  ·  Dispatch a trip with orders of different kinds
Area: orders, public.set_job_dispatch (migration 20261228000700, DL-5421)

What changes
1. When one order of a trip goes out with a team or a lead worker,
   another order of the trip whose workspace takes no team no longer
   stops it. That order goes with the assigned person alone.
2. When the order that goes out takes no team, the other order keeps its
   own team and lead worker, except people who no longer work at the
   branch or whose sign-in is blocked, as dispatch itself refuses them.
   If only an external driver goes, nobody stays on it.
3. A workspace that uses a lead worker can send out an order without
   choosing one. Until now that ended in an error.

What could go wrong
The other order of the trip shows only the assigned person, although
more people travel. Its own workspace says that it takes no team.

Recommendation: Approve.
```
