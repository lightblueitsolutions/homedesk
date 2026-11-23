# Tier C review cards: Pay Later (Phase 2 step 5)

Cards from the Phase 2 step 5 thread (Phase 2 section 7, milestone P2-M2). Decisions: DL-700 to DL-710. Tests: 133 database tests (94_pay_later: the door, settings and the mode switch, limits, the charge and the manager's override, the job panel, settlement and cash in hand, repeat taps, corrections, write-off, cancel reversal with Pay Later on and off, the end-of-save line check, merge, the list, the reminder template and two companies), existing money, payment mode and Phase 2 schema tests updated for the unlocked mode, three two-connection races (12 checks) and 14 unit and screen tests.

```
TC-P2M2-51  ·  Pay Later switch and payment mode
Phase list item: Phase 2, items 3 and 4 (Pay Later mode, limits)
Area: Money settings, payment modes

What changes
The built-in Pay Later payment mode is unlocked for every company but
stays off. The Owner's new "Pay Later settings" screen switches Pay
Later on or off and sets the default limit; the mode follows the
switch. The payment modes screen shows the Pay Later toggle fixed.

What could go wrong
- Pay Later is on for a company that did not choose it.
- Someone other than the Owner switches it on, or turns the mode on
  directly and skips the switch.
- Switching it off wipes or hides money already owed.
How we guard against it
- The mode stays off after the change; only the Owner's switch turns
  it on (database checks "is the Owner"). Tested.
- A direct change of the mode's on/off is refused by the database
  (pay_later_switch), and the screen and server refuse it too. Tested.
- Switching off only stops new charges; balances stay and can still
  be settled, written off, corrected or reversed. Tested.

Can it be undone?
Yes. The Owner switches it off again.

Recommendation
Approve.
```

```
TC-P2M2-52  ·  Pay Later charge at the final payment, limit and override
Phase list item: Phase 2, item 4 (limits, manager override)
Area: Money (payments, wallets)

What changes
A final payment can be taken in the Pay Later mode for a job with a
customer. It is charged to the customer's Pay Later account in the
same save. Above the customer's limit (own limit, else the company
default, default 0) a person with "Set Pay Later limits" can allow it
with a reason. Branch managers can set the limit of any customer of
the company (customers are company-wide).

What could go wrong
- A customer goes above their limit without a manager's reason.
- Two payments at the same moment both pass the limit check.
- Pay Later used for an advance or a refund, or on a job with no
  customer, or charged to another customer's account.
- A receptionist sets limits or overrides them.
How we guard against it
- The database refuses above the limit unless the person holds the
  permission, sees the branch and gives a reason; the reason is kept
  and the entry marked above limit. Tested.
- The customer's account row is locked first: a second payment waits
  and is then refused (two-connection race check).
- Final only, customer required, switch on, the job's own customer
  only: all refused by the database otherwise. Tested.
- Not on a walk-in whose number is still pending, and a job on Pay
  Later keeps its customer (only a merge moves it, with the balance),
  so the amount owed can never be left on the wrong record (DL-710,
  after the independent review). Tested.
- Setting limits needs "Set Pay Later limits" (branch managers by
  default); a receptionist and the other company are refused. Tested.

Can it be undone?
Yes, by a "less" correction with a reason (the charge comes off the
account in the same save). Nothing is edited or deleted.

Recommendation
Approve.
```

```
TC-P2M2-53  ·  Pay Later settlement (paying back) and cash in hand
Phase list item: Phase 2, item 3 (Pay-later list, settlement)
Area: Money (payments, cash handover)

What changes
"Record settlement" on the customer's Pay Later card: branch, mode,
amount, who has the money. It is a payment line of kind "Pay Later
settlement" on the customer's oldest unpaid Pay Later job. Cash goes
into that person's cash in hand and through handover and the day
close. Bills leave settlements out of their totals.

What could go wrong
- A settlement of more than is owed, or the balance going below zero.
- A settlement counted twice: once on the bill and once on the account.
- Cash recorded for someone of another branch, or by a person without
  payment rights.
- A double tap saves it twice.
How we guard against it
- Not more than owed; the account row is locked, and a write-off at
  the same moment waits and is then refused (race check).
- Bill totals, refunds and the job panel leave settlements out; only
  the account changes. Tested.
- Needs "Record payments" in full and a branch the person sees; the
  collector must be the person or an active staff member of that
  branch. Tested.
- One-time request key: a repeat returns the first save. Tested.

Can it be undone?
Yes, by a correction of the settlement line with a reason; the amount
goes back on the account.

Recommendation
Approve.
```

```
TC-P2M2-54  ·  Cancel reversal and corrections of Pay Later lines
Phase list item: Phase 2, item 4 (cancel reversal)
Area: Money (payments, wallets, jobs)

What changes
Cancelling a job that was put on Pay Later writes a "less" correction
of that payment and takes it off the account, for no more than is
still owed. Corrections of Pay Later finals and of settlements change
the account in the same save. At the end of every save the database
checks that each Pay Later and settlement line has its account entry.

What could go wrong
- A cancel after the customer already paid pushes the account below
  zero.
- A correction changes the bill but not the account, or the reverse.
- A correction "more" puts money on Pay Later behind the limit check.
How we guard against it
- The reversal is the smallest of what is left on the payment, what
  is paid above the bill and what is owed; a settlement at the same
  moment makes the cancel wait and reverse nothing (race check).
- Every line and its entry are written in the same save, and the
  end-of-save check refuses a line without its entry, whoever writes
  it. Tested.
- A "more" correction into Pay Later is refused. Tested.
- Only Pay Later lines can be corrected down in a switched-off mode;
  every other mode keeps the Phase 1 rule (DL-710). Tested.

Can it be undone?
Yes, by a further correction with a reason. Nothing is edited.

Recommendation
Approve.
```

```
TC-P2M2-55  ·  Pay Later write-off (Owner only)
Phase list item: Phase 2, item 3
Area: Money (wallets)

What changes
The Owner can write off what a customer owes on Pay Later, with a
reason. It is an account entry only: no bill or cash changes.

What could go wrong
- Someone other than the Owner writes off money.
- A write-off of more than is owed.
- One company writes off another company's balance.
How we guard against it
- Checked as "is the Owner" (DL-212); a branch manager is refused.
  Tested.
- Not more than owed; the account row is locked (race check).
- Every Pay Later action is scoped to the person's own company; the
  other company is refused for limits, settlements and every read
  (tested); a write-off uses the same customer lookup.

Can it be undone?
No, a write-off stays on record. A mistake is fixed by charging the
customer again through a Pay Later final.

Recommendation
Approve.
```

```
TC-P2M2-56  ·  Pay Later on customer merge, the list and the reminder
Phase list item: Phase 2, item 3 (Pay-later list); Build Brief 3.6
Area: Customers (merge), money reads, message templates

What changes
Merging two customers moves the Pay Later balance with two account
entries (moved out, moved in); the kept customer takes the merged
customer's limit if they have none. A new "Pay Later" list under
Money, a Pay Later card on Customer 360, and a "Pay Later reminder"
message template event that fills {amount due}.

What could go wrong
- A merge loses or doubles money owed.
- Someone without the right sees balances, or the other company's.
- The reminder sends a message without the staff member seeing it.
How we guard against it
- Both accounts still equal their entries after the merge; history
  and the oldest unpaid job are found over both. Tested.
- Reads return nothing to people without "customers in full", "all
  cash" or "Set Pay Later limits", and nothing across companies.
  Tested.
- The reminder is shown first and opened in WhatsApp by the person;
  HomeDesk sends nothing.

Can it be undone?
Merge cannot be undone (existing rule); the balance moves with it.
The list, card and template event can be removed; no data depends on
them.

Recommendation
Approve.
```
