# Tier C review cards: Recurring orders

Phase 2 section 5 and milestone M7. Decisions: DL-6100 to DL-6114. Migrations: 20270103000000_m7_recurring_plans.sql, 20270103000100_m7_recurring_run.sql, 20270103000200_m7_recurring_pages.sql, 20270103000300_m7_recurring_figures.sql. Tests: 99_m7_plans.test.sql, 99_m7_recurring_run.test.sql, 99_m7_recurring_pages.test.sql, 99_m7_recurring_review.test.sql, 99_m7_recurring_speed.test.sql, 99_std61_location_walk.test.sql, tests/acceptance/recurring.spec.ts.

```
TC-P22M7-01  ·  Recurring orders: who makes, sees and changes them
Area: recurring_plans, recurring_plan_dates (new), recurring_plan_calls,
      recurring_plan_changes, follow_up_items, attachments (approval
      photo or document), flag_types.stops_contact, message_templates,
      public.recurring_action and the five read functions, one report

What changes
People with "Create and change recurring orders" (Super Admin, Branch
Manager and Receptionist by default) make a recurring order for a
customer: what, where, how often, from when until when, and who
offered it. The customer is called and says yes before anything is
made. One date can be skipped or moved; the whole can be changed,
paused, resumed or stopped, each time with a reason that is kept.
A photo or document can show that the customer agreed.
A customer flag can say "Do not contact": it pauses their recurring
orders. No existing flag says so by itself.
The person who offered it stays on it once the customer says yes.

What could go wrong
- Someone sees or changes the recurring orders of a location that is
  not theirs, or of another company.
- The approval photo is seen by someone who should not.
- Someone puts themselves on a recurring order as the person who earns.
- A customer who asked not to be contacted is called or gets orders.
- The free text of a removed customer stays.
How we guard against it
- The database checks the right and the location on every save and
  read; every page and list was tried from another location, with
  Orders switched off, and from a second company. Tested.
- The file is private; its link ends after 10 minutes. Tested.
- The name is fixed from the customer's yes, whatever happens later.
  Tested.
- Such a flag pauses at once and takes their calls off the lists, also
  when two customers are joined; a person must resume. Tested.
- Removing a customer ends their recurring orders and clears the text
  and the file. Reasons in the locked history are no longer shown.
  Tested.

Can it be undone?
Yes. One switch for the company hides recurring orders and stops new
ones; what exists stays in the database.

Recommendation
Approve.
```

```
TC-P22M7-02  ·  Orders that appear by themselves
Area: app.run_recurring_orders inside the one every-minute job,
      app.recurring_place, jobs (order_source "recurring",
      recurring_for_on), notifications, follow_up_items

What changes
Some days before each date (2 by default) HomeDesk makes the order. It
stands in the first stage like a typed one, and its page says which
recurring order made it. A closed day or a holiday moves it to the
next open day. A recurring order of the kind "Reminder call" puts a
call on the list instead.
HomeDesk pauses a recurring order by itself, writes why on it and tells
the managers and whoever offered it: after three calls without an
answer, when the workspace or location is closed, when the address is
gone, and when the customer asked not to be contacted. For the last two
the desk gets a task as well.
The customer notices nothing new: no message goes out by itself.

What could go wrong
- An order is made twice for one date.
- Orders are made that nobody wants.
- After a stop of the system old orders appear, or are forgotten.
- Somebody earns twice for one order.
- The expected amount is taken for a bill.
- Many recurring orders slow the product down.
How we guard against it
- The database holds one order for each recurring order and date, also
  when the job runs twice. Tested.
- Nothing before the customer's yes; always a last day, at most the
  company's longest time; the person who offered it is reminded 7 days
  before the end. Tested.
- A date missed by one day is made for the next open day; an older one
  is listed for the desk, never made silently. Tested.
- No first-entry incentive for these orders. Tested.
- Each order has its own bill, typed as today. Tested.
- They are made in pieces of three seconds. 1,000 on one day, out of
  10,000, are tested; 10,000 on one day took 14 such pieces when
  measured once.

Can it be undone?
Yes. The same switch stops it at once. Orders already made can be
cancelled like any other.

Recommendation
Approve.
```
