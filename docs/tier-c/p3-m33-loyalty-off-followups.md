# Tier C review cards: Everyday work while Loyalty is switched off (fix to Phase 4 step 3)

Bug on main from PR 75 (module switch): a company whose Loyalty module is off by plan or override, while its own loyalty settings are still on, could not complete any job. Checking further, the same guard also stopped Pay Later completely, cancelling a job paid partly with points or carrying a voucher, and cutting an invoice paid with points. Decisions: DL-1840 to DL-1848. Migration: 20261203500000_p4_loyalty_off_followups.sql. Tests: 95 database tests (99_loyalty_off_followups), plus every existing database suite run unchanged.

```
TC-P3M33-01  ·  Jobs complete while Loyalty is off; no points earned
Phase list item: Phase 4, Tier C item 3 (module switch layer); Phase 3 section 4.2
Area: app.points_earn_for_job (wrapper; earlier version kept as *_core)

What changes
With Loyalty off, completing a job no longer tries to give points, so
the job completes. Nothing is earned while Loyalty is off. With
Loyalty on, earning is exactly as before.

What could go wrong
- Points are still earned while Loyalty is off.
- Points stop being earned while Loyalty is on.
- One company's switch affects another company.
How we guard against it
- Tested through the real jobs door: Loyalty off (by override, and by
  a plan without Loyalty), the job completes and earns 0; Loyalty
  back on, a job of 800 earns 8 (1%).
- The earlier earning function is called unchanged when Loyalty is
  on (renamed, not copied).
- Tested with two companies: company B earns while company A is off,
  and B's plan without Loyalty leaves A on.

Can it be undone?
Yes: a later migration can restore the earlier function. No data is
changed by this migration.

Recommendation
Approve.
```

```
TC-P3M33-02  ·  No late compensation while Loyalty is off
Phase list item: Phase 3 section 8.3; Phase 4 Tier C item 3
Area: app.tg_jobs_late_compensation

What changes
A job completed after the promised time no longer gets a suggested
or given compensation while Loyalty is off (before, the job could not
be completed at all). Compensations already made stay as they are.

What could go wrong
- A customer misses a compensation the company wanted to give.
How we guard against it
- Compensation is a Loyalty benefit (PR 75 review S2-3); a company
  without Loyalty has switched these benefits off.
- Tested: Loyalty off, late job completes, no compensation; Loyalty
  back on, a late job gets its 20 points "given" as before.

Can it be undone?
Yes: code only; no data changes.

Recommendation
Approve.
```

```
TC-P3M33-03  ·  Cancels and invoice cuts still settle points and vouchers
Phase list item: Phase 3 sections 4.2 and 5.3; Phase 4 Tier C item 3
Area: write guard (app.tg_p4_write_guard), app.points_give_back_over,
      app.points_reverse_batch, app.tg_jobs_voucher_cancel

What changes
While Loyalty is off, everyday steps can still settle loyalty records
made earlier: points paid on a bill go back when the job is cancelled,
its invoice is cut or its fee lowered; earned points are taken back
when an invoice is cut after Completed or Pay Later is written off; a
cancelled job releases its voucher; an urgent surcharge can be taken
off (marking urgent stays refused). Only these database steps get a
short "follow-up permission"; the Loyalty screens stay refused.

What could go wrong
- Someone uses the permission to spend points or change loyalty
  settings while Loyalty is off.
- The permission stays open for later steps.
- Points or money end up wrong.
How we guard against it
- Nobody can open the permission through HomeDesk: its functions are
  not callable by a signed-in person or the server key (tested), and
  the app's data API reaches only HomeDesk's own public functions,
  none of which sets it. The guard lets
  a loyalty row through only while it is open and never remembers
  the pass for the rest of the request.
- Each step closes it again (tested).
- Tested: cancelling a bill paid with 100 points gives the 100 back;
  cutting a 500 bill (200 points, 300 cash) by 250 gives the 200
  points back (never as cash); cutting a completed 1,000 invoice by
  half takes back half its earned points (5 of 10); the voucher is
  released; a Pay Later write-off takes back the 10 points earned on
  that sale; waiving a fee paid with points gives its 30 points back;
  an urgent surcharge of 50 comes off (bill 450 to 400).
  Spending points, saving settings, applying a voucher and
  giving free delivery are still refused with "module off".

Can it be undone?
Yes: code only; no data changes.

Recommendation
Approve. For Ibrahim to confirm the choice (DL-1842): the other
choices were to refuse these cancels and cuts (work stops) or to
skip the settlement (customer loses points, or keeps points for
money refunded).
```

```
TC-P3M33-04  ·  Pay Later works whatever the Loyalty switch
Phase list item: Phase 2 section 7 (Pay Later); Phase 4 Tier C item 3
Area: app.p4_table_module, guard re-attach, new trigger
      a1_p4_wallet_loyalty_guard on wallet_entries

What changes
Customer wallets hold the Pay Later balance, which is part of Money
(never switched off). PR 75 had filed them under Loyalty, so with
Loyalty off no Pay Later limit, charge, repayment or write-off could
be saved. They now follow only the company state guard (Active or
not). A prepaid sale (memberships, PR 84) still follows the Loyalty
switch; spending or giving back prepaid money already paid does not.
New workspaces always get their empty Loyalty and Appointments
settings rows, so a company on a plan without them can add
workspaces (the setup wizard needs this).

What could go wrong
- Prepaid packages can be sold while Loyalty is off.
- Tables of the referrals and memberships steps (promoter pay lines,
  shared wallet links) lose their Loyalty guard.
- A later migration puts the wallet tables back under Loyalty.
- A read-only or suspended company writes Pay Later.
How we guard against it
- Prepaid sales have their own guard trigger, which re-attaching the
  plain guards never removes (its definition is tested here; its
  effect can only be tested once PR 84 adds prepaid entries).
- The rule is written in the migration, DL-1844 and the hosted
  sandbox notes. This migration holds the one complete list, with
  those two tables named ahead (tested); the other steps no longer
  restate it.
- The company state guard is unchanged and still applies to wallets.
- Tested: with Loyalty off, a limit is set, a 600 bill goes on Pay
  Later and the job completes, a repayment is recorded, an open Pay
  Later job is cancelled (charge reversed) and a balance is written
  off.
- Adding a workspace or linking it to a branch while Loyalty or the
  Appointments add-on is off works again (review B1): its empty
  default settings rows are always made, and stay read-only while
  the module is off (DL-1848, tested).

Can it be undone?
Yes: code only; no data changes.

Recommendation
Approve.
```

```
TC-P3M33-05  ·  Free delivery is paused while Loyalty is off
Phase list item: Phase 3 section 8.1; Phase 4 Tier C item 3
Area: app.offers_free_delivery_active

What changes
While Loyalty is off, free delivery is not in force, so a delivery
fee can be charged to every customer. Before, the fee stayed locked
off and the entitlement could not be removed (Loyalty records are
read-only while off). Entitlements are kept and apply again when
Loyalty is switched back on. No "free delivery ending" alert is
sent while Loyalty is off.

What could go wrong
- A customer promised free delivery is charged a fee while the
  company's plan has no Loyalty.
How we guard against it
- Free delivery is a Loyalty benefit (PR 75 review S2-3). A voucher
  already on an open bill still keeps that bill's fee off.
- Tested: Loyalty off, a fee of 40 is charged (bill 140); Loyalty
  back on, the fee is refused again for that customer.

Can it be undone?
Yes: code only; no data changes.

Recommendation
Approve. For Ibrahim to confirm (DL-1845).
```
