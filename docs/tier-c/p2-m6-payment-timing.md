# Tier C review cards: Delivery payment modes (Pay on delivery, Advance payment, collect at the last step)

Cards from the payment modes thread (Ibrahim's message of 23 Nov 2026). Decisions: DL-850 to DL-864 (DL-861 to DL-864 come from the independent review). Built on the driver pay branch (PR 47, which contains Pay Later, PR 46): merge after both. Tests: 86 new database tests (99_payment_timing, including a stale window, the external driver's cash and several orders saved at once: defaults, who may choose, append-only choices, the one-save last step with every refusal leaving nothing behind, repeats, field person cash, "only the assigned person", two companies); separation and append-only checks for the new table run in 10_separation and 00_catalogue; the whole database suite (5,909 tests, 44 files) passes locally. Two new two-connection race checks: two people completing the same job at once take the money once, and a double tap is answered as a repeat. 14 new unit and screen tests. The owner-flow browser test now collects the payment on a phone through the new window and checks 320 and 360 px for sideways scrolling.

```
TC-P2M6-01  ·  How an order is paid: workspace default and a choice per order
Area: Database schema (one new column on workspaces, one new append-only table)

What changes
Each workspace gets an "Advance payment" switch, off by default, so every
order is Pay on delivery unless the company says otherwise. A new table
keeps the choice for one order when someone changes it. A change adds a
row; the latest row wins; rows are never edited or deleted. No money is
stored in it.

What could go wrong
- One company sees or changes another company's choices.
- Someone edits or deletes the history of a choice.
- Staff without the right permission change the company default.
How we guard against it
- The table has a required company id, row level security, read-only
  access for signed-in users and no direct writes at all. The two-company
  separation tests cover it automatically. Tested.
- Update, delete and truncate are refused by the database. Tested.
- The default changes only through the existing workspace rules ("Manage
  settings"); a receptionist and another company's Owner change nothing.
  Tested.

Can it be undone?
Yes. The column and table can be dropped; payments do not depend on them.

Recommendation
Approve.
```

```
TC-P2M6-02  ·  Who may change how one order is paid
Area: Permissions, money action (set_payment_choice)

What changes
Reception chooses Pay on delivery or Advance payment on the first entry
form; staff can change it on the job sheet while the job is open.
Allowed: anyone who records money on the job or records first entries
in its branch.

What could go wrong
- A verifier or field person not on the job changes it.
- It changes after the job is closed.
How we guard against it
- Checked in the database, not only on the screen: a verifier is refused,
  a field person not on the job cannot even find it, another company gets
  "not found", a closed job is refused. Tested.
- Every change is in the activity log with the verified visitor address.
  Tested.

Can it be undone?
Yes. Choosing again adds a new row; nothing is lost.

Recommendation
Approve.
```

```
TC-P2M6-03  ·  The last step: invoice, payment in several modes and Completed in one save
Area: Money (payments, invoice rows), completion

What changes
"Move to Completed" (desk) and "Complete" (phone) become "Collect payment
and complete" when money is due or the invoice is missing. One window
asks for the invoice number and amount if there is none, then the
payment: one line filled with the full amount, or split across up to six
of the company's payment modes. One save records the invoice row, each
payment line and Completed together.

What could go wrong
- Part of the save is kept when another part is refused (money recorded
  but the job not completed, or the reverse).
- A double tap, or two people saving at once, records the money twice.
- A window opened earlier saves an invoice or money someone else already
  entered.
- The new path skips a money or completion rule.
- Cash taken at the door does not reach the cash handover.
How we guard against it
- One database transaction: a part payment, too much, a switched-off
  mode or "only the assigned person" refuses the whole save and leaves no
  invoice row, no payment and the job open. Tested.
- Every part has its own one-time key made from the save's key; repeating
  the save returns the same answer and takes no money twice. The job is
  locked first, so a second person saving at the same moment waits and
  is then refused. Tested, including two-connection race checks.
- The window sends the amount it showed; if the amount due changed or the
  invoice was entered meanwhile, the save is refused and nothing is kept.
  Tested.
- Each part runs the existing reviewed function with every rule (active
  mode, balance, Pay Later limit and manager override, required job
  details, proof of delivery, uploads, "only the assigned person").
  Nothing is bypassed. Balance, too much, switched-off mode, missing
  invoice and "only the assigned person" tested here; the other rules
  keep their own existing tests.
- "Who has the money" (me, someone on the job, or the external driver)
  starts on whoever did the job, so a driver's cash goes to the driver's
  cash in hand and handover, not to the desk. Tested.
- Money stays append-only: mistakes are fixed with corrections, as before.

Can it be undone?
The screen change, yes. Recorded payments follow the usual correction
rules (never edited or deleted).

Recommendation
Approve.
```

```
TC-P2M6-04  ·  Payment panel: no full payment asked before the last step
Area: Money screens (job sheet payment panel, phone job screen)

What changes
The fix Ibrahim asked for: the job sheet no longer shows "Take final
payment" as its main button, and "Collect the balance due" and "Add the
invoice rows" are no longer listed as blockers at earlier stages such as
Ready for pickup. The panel shows how the order is paid, with two big
buttons to change it. For Advance payment orders, "Take advance" is the
main money action. Invoice rows can still be added at any stage.

What could go wrong
- A job can no longer be completed because the final payment button is
  gone.
- Staff do not see that an order still needs money.
How we guard against it
- The collect window replaces it on both the desk and the phone; the
  database still refuses Completed while money is due, so nothing can
  close unpaid. Tested (database and browser).
- The panel still shows Grand total, Paid and Balance due, and the
  completion button says "Collect payment and complete" while money is due.

Can it be undone?
Yes. Screen only.

Recommendation
Approve.
```

```
TC-P2M6-05  ·  One new read: how an order is paid and what its last step needs
Area: Database read (money_job_payment)

What changes
A read for the job sheet, first entry and phone: Advance or Pay on
delivery, the workspace default, whether this person may change it or
collect, whether the invoice is still needed, the balance and the amount
paid. No customer details.

What could go wrong
- Someone reads another company's or another branch's order.
How we guard against it
- It answers only for jobs the person can already see; another company
  gets nothing; signed-out visitors cannot call it. Tested.

Can it be undone?
Yes. The read can be dropped.

Recommendation
Approve.
```
