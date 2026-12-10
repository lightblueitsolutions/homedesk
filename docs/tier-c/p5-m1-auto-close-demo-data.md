# Tier C review cards: Auto-close orders and daily demo data

Ibrahim's request of 10 Dec 2026 (11:47 PM IST): demo data in every scenario for the Demo Healthcare sandbox, loaded every day after 12:01 AM, and an option that closes open orders by themselves at 11:59 PM. His choice on the decision card: "All open orders the rules allow". Decisions: DL-2520 to DL-2524, DL-2530 to DL-2541. Migrations: 20261211060000_auto_close_orders.sql, 20261211060100_demo_refresh.sql. Tests: 51 database tests (99_auto_close_demo, two-tenant), the cron safety checks (99_cron_lock_safety, now 16), and two screen tests.

```
TC-P5M1-01  ·  Auto-close orders: the setting
Area: tenant_settings.is_auto_close_on / auto_close_at,
      public.auto_close_action, Settings > Job rules

What changes
A company switch "Auto-close open orders every day", off for every
company, with a time (default 11:59 PM, company time zone). Only
evening times, 6:00 PM to 11:59 PM, so a close never sweeps the next
day's orders (DL-2535). A close moment that passed before the switch
was saved is not acted on (DL-2537). The save uses the one-time key
(DL-2538).

What could go wrong
- Someone other than the Owner switches it on.
- It is on for a company that did not ask for it.
How we guard against it
- Owner only, checked by the screen and again by the database as the
  person's live session; the door is server-only. Tested.
- Off by default for every company; tested for both test companies.
- A time after midnight or before 6 PM is refused by the screen, the
  door and the database. Tested.

Can it be undone?
Yes. Switch it off.

Recommendation
Approve.
```

```
TC-P5M1-02  ·  Auto-close orders: the daily run
Area: app.run_order_auto_close (every minute), job_stage_history
      events auto_closed and auto_close_skipped

What changes
In the hour after the company's time, each still-open order is moved
to Completed, by the system, if every completion rule allows it:
invoice, nothing left to pay (or the payment stage), proof, uploads,
checklist, required fields, verification. Orders a rule stops stay
open and their history says why, once a day. Pending leads, orders on
hold, put off, waiting for a cancel decision, or for a later day are
never closed. Points, driver pay, incentives and the rest follow from
Completed exactly as for a person's completion. Late-delivery
compensation does not: the close time is not the delivery time
(DL-2536).

What could go wrong
- An order with money still due is closed and the money is lost.
- An order is closed again and again, or by surprise next morning.
- A customer gets a "you were late" compensation because the order was
  only closed at 11:59 PM.
- The run touches another company.
- The run deadlocks with a person's save.
How we guard against it
- The same money blockers as a person's completion; nothing about
  money is written. Tested (an unpaid order stays open).
- Acts only in the hour after the time; a closed order is no longer
  open; the "not closed" note is written once per day. Tested.
- The late-compensation rule is skipped for the day-end close only; a
  person's late completion still gives it. Tested both ways.
- Only companies with the switch on; the other company's orders and
  history are untouched. Tested.
- Same lock rules as the other minute runs (short wait, no strong
  lock, a busy order is left for the next minute). Tested.

Can it be undone?
An auto-closed order is Completed like any other: the usual
corrections apply. Nothing is deleted.

Recommendation
Approve.
```

```
TC-P5M1-03  ·  Demo sandbox list
Area: public.demo_sandboxes, public.demo_refresh_days

What changes
A platform list of sandbox companies that get demo data. Only the
Super admin (and Support, read only) sees the list; a company's Owner
sees only their own row. Nobody signed in to a company can write it.

What could go wrong
- A real company puts itself on the list and fills with fake orders.
How we guard against it
- No write rights for anyone signed in; row rules allow reading only.
  Tested (an Owner cannot switch it on).
- Two-tenant separation checks run on both new tables.

Can it be undone?
Yes. Switch the company's row off.

Recommendation
Approve.
```

```
TC-P5M1-04  ·  Daily demo data: what is written
Area: app.demo_refresh, app.demo_payment

What changes
For a company on the list: 60 customers (addresses, family members,
VIPs, notes, flags), 12 leads with calls, 2 announcements, and each
day about 18 to 22 orders over all its workspaces. Earlier days are
written as they ended (completed with invoice and payments in cash,
UPI, card, advance and Pay Later; cancelled with each reason; leads
cancelled when not confirmed), with the field staff's evening cash
handovers (one person's last day left in hand on purpose), ratings,
complaints in every status and a repeat visit. Today's orders are
open in every stage. Each run first finishes earlier days' demo
orders still open (invoice, UPI payment at the desk, completed) and
hands over earlier days' field cash, so the demo never piles up
(DL-2539). Words (names, places, what is ordered) come from the
company's own demo pack, never from the product.

What could go wrong
- Money rows that do not add up (Pay Later, points, balances).
- Demo records land in another company.
- A second run doubles everything.
How we guard against it
- Every money check of the database runs on it (deferred checks);
  every completed demo order has no money due. Tested.
- Every record is the sandbox company's own; the other company's
  orders, customers, money and history are unchanged. Tested.
- Fixed ids and one row per loaded day: a second run adds nothing.
  Tested. The next day's run finishes the open demo orders. Tested.
- One refused order is left out, the error is kept on the sandbox
  row, and every money check runs before the run ends (DL-2540).

Can it be undone?
Not deleted (business records are never hard-deleted). The sandbox
holds no real data.

Recommendation
Approve.
```

```
TC-P5M1-05  ·  Daily demo data: the schedule
Area: app.run_demo_refresh (every 15 minutes), pg_cron

What changes
At 5, 20, 35 and 50 minutes past each hour, each sandbox company whose
day has begun (from 12:05 AM its time) and is not yet loaded gets that day's data. After
the 11:59 PM auto-close, so new orders are never swept the same night.

What could go wrong
- It fills a company that is not a sandbox, or a paused one.
- One company's failure stops another's.
How we guard against it
- Only companies on the list, switched on, and Active. Tested.
- Each company in its own step; a failure is logged and retried.

Can it be undone?
Yes. Switch the company's row off.

Recommendation
Approve.
```
