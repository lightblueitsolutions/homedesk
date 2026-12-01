# Tier C review cards: Module switch, plans, branch limits, company states, SMS price (Phase 4 steps 3, 6, 7 and 8)

Cards from the second Phase 4 thread (P4-M2; Phase 4 sections 4.3, 6, 7, 8 and 9; Tier C list items 3, 6, 7 and 8): the module switch layer, plan and override changes, branch limits, upgrade and downgrade, the company states with automatic moves and the removal process, subscription payments and SMS prices. Decisions: DL-1517 to DL-1534. Migration: 20261202800000_p4_modules_and_states.sql. Tests: 71 database tests (99_p4_modules_states), unit tests for the navigation filter, company plan reader, price input and company file removals, plus the existing suites run unchanged.

```
TC-P4M2-01  ·  Module state per company
Phase list item: Phase 4, Tier C item 3 (module switch layer)
Area: app.module_on, public.my_company_plan

What changes
Each company's modules are worked out from its plan, its overrides
and the Appointments add-on. Required modules are always on.

What could go wrong
- One company's plan switches another company's modules.
- A required module goes off and the company cannot work.
How we guard against it
- The answer depends only on that company's own rows. Tested with
  two companies.
- Required modules are on whatever the plan or override says; the
  database refuses switching them off in a plan or an override.

Can it be undone?
Yes: change the plan or override back; no data is touched.

Recommendation
Approve.
```

```
TC-P4M2-02  ·  Switched-off modules are read-only
Phase list item: Phase 4, Tier C item 3
Area: write guard trigger on every company table, menus, proxy

What changes
When a module is off, its pages and menu items are hidden and its
records can still be read but not created, changed or deleted.

What could go wrong
- Data of a switched-off module is lost.
- A person writes to it through a server door.
- A new table added later is not guarded.
How we guard against it
- Nothing is deleted; reading stays. Tested.
- The guard is a database trigger, so it holds for every door, not
  only the screens. Tested through a door.
- app.p4_attach_write_guards() re-syncs; later migrations must call
  it (rule written in the migration and DL-1518).

Can it be undone?
Yes: switching the module on again makes the records writable.

Recommendation
Approve.
```

```
TC-P4M2-03  ·  Upgrade and downgrade
Phase list item: Phase 4, Tier C item 6
Area: platform_tenant_action change_plan, hourly run

What changes
An upgrade applies at once. A downgrade waits for the first day of
the next billing cycle; the hourly run applies it.

What could go wrong
- A downgrade cuts modules mid-cycle the company has paid for.
How we guard against it
- The date is the day after paid until (tested: paid until 31 Dec,
  downgrade from 1 Jan). Choosing the same plan cancels it.

Can it be undone?
Yes: choose the plan again.

Recommendation
Approve.
```

```
TC-P4M2-04  ·  Branch limit
Phase list item: Phase 4, Tier C item 6
Area: branches trigger, set_branches

What changes
A company cannot have more active branches than its plan allows.
Message: "Your plan allows N branches. Contact HomeDesk to add
more." Existing companies have 1000 until the Super admin sets it.

What could go wrong
- Two people add branches at once and pass the limit.
- The limit is set below what is already in use.
How we guard against it
- The subscription row is locked before counting.
- The door refuses a number below the active branches. Tested.

Can it be undone?
Yes: raise the number.

Recommendation
Approve.
```

```
TC-P4M2-05  ·  Read-only and paused companies
Phase list item: Phase 4, Tier C item 7
Area: write guard, session check, my_session, public links

What changes
Read-only: everyone reads, nobody changes, a banner says so.
Suspended or scheduled for removal: everyone is signed out at once
and cannot sign in; tracking, rating and customer location links
answer "not found". One exception: the Owner of a company scheduled
for removal can still sign in, sees only the "Download company data"
screen, and can change nothing (TC-P4M2-09).

What could go wrong
- A paused company keeps working through an open tab.
- Another company is affected.
How we guard against it
- The session check itself refuses, so every read rule and door
  stops on the next request. Tested.
- A server door acting for an ended session cannot write into a
  paused company either (the guard refuses). Tested.
- Tested that the other company keeps writing and its links work.
- Every new public link added later must check app.tenant_paused
  the same way (rule in DL-1521).

Can it be undone?
Yes: the Super admin sets Active, or records a payment.

Recommendation
Approve.
```

```
TC-P4M2-06  ·  Automatic state moves and payments
Phase list item: Phase 4, Tier C item 7
Area: app.run_subscription_states (hourly), record_payment,
      reverse_payment, set_paid_until

What changes
Day after paid until: Read-only. 30 days later: Suspended. 90 days
suspended: Scheduled for removal (never removed by itself).
Recording a payment extends paid until and brings the company back
to Active. Reversals fix mistakes.

What could go wrong
- A paying company is locked out.
- A payment is recorded twice.
- History is lost.
How we guard against it
- Companies without paid until never move; payments move them back
  at once. Tested.
- A manual move to Active needs a paid until of today or later, so
  the hourly run cannot undo it an hour later; a payment brings a
  company back only when its new paid until is not in the past.
  Tested with two hourly runs after the move.
- One company's failure in the hourly run is rolled back on its own
  and logged; the other companies still move. Tested.
- A request key makes a double tap count once. Tested.
- Payments and state history are append-only; every move has a
  reason and who (system or Super admin). Tested.

Can it be undone?
Yes: set the state or paid until by hand with a reason; reverse a
payment.

Recommendation
Approve.
```

```
TC-P4M2-07  ·  Plan editing and SMS prices
Phase list item: Phase 4, Tier C items 6 and 8
Area: set_plan, set_sms_default, set_sms_price, Plans screen

What changes
The Super admin edits plan names, branches included, prices,
offered or not and modules; sets the platform default SMS price
and a per-company SMS price.

What could go wrong
- A made-up price is charged.
- A required module is removed from a plan.
How we guard against it
- Prices stay Not set until Ibrahim enters them (DL-1508).
- Refused by the database. Tested. Every change logged with old
  values.

Can it be undone?
Yes: edit again; SMS prices keep their history.

Recommendation
Approve.
```

```
TC-P4M2-08  ·  Who may use the platform door
Phase list item: Phase 4, Tier C items 6 to 8
Area: public.platform_tenant_action, /api/platform/subscription

What changes
One server-only door for all Super admin changes.

What could go wrong
- Support or a company Owner changes a subscription.
How we guard against it
- The route checks Super admin; the database checks again as the
  caller's live session. Owner and Support refused. Tested.

Can it be undone?
Not applicable (access rule).

Recommendation
Approve.
```

```
TC-P4M2-09  ·  Removing a company
Phase list item: Phase 4, Tier C item 7 (destructive)
Area: remove action, app.p4_remove_tenant_data, file removal run

What changes
A company scheduled for removal at least 7 days ago can be removed
by the Super admin by typing its name and a reason. All its data,
sign-ins and files are deleted, including its activity log and its
SMS credit ledger. Its name, billing records (subscription,
payments, SMS prices), state history and the activity entry of the
removal itself stay.

Before removal, the company's Owner can download everything: while
the company is scheduled for removal, the Owner (and nobody else,
never an AI assistant) can still sign in and sees only the "Download
company data" screen. The download is one file with every row of
every company table and a list of stored files, read as the Owner.
Nothing can be changed. Any Owner can also use it from Settings.

What could go wrong
- The wrong company is removed.
- Removal happens by itself.
- Another company's rows are deleted.
- The append-only rules stay off afterwards.
How we guard against it
- Only from Scheduled for removal, which only comes from Suspended;
  7-day wait; typed name; reason. Tested.
- The hourly run never removes. Tested.
- Deletes filter on the one company; the other company keeps all
  rows. Tested.
- Triggers are switched off only inside the removal's own
  transaction and back on before it ends; tested afterwards. Any
  failure rolls everything back.
- If the company's tables are busy, removal waits at most 5 seconds
  for each lock, then stops with "busy" and changes nothing.
- The server key cannot call the removal or state steps directly;
  only the Super admin's door and the hourly run can. Tested.
- The download gives only the Owner's own company, without link code
  hashes, device push keys or sign-in codes. Tested.

Can it be undone?
No. This is the one step that cannot be undone, which is why it
waits 7 days and needs the typed name. Only use for a real company
with Ibrahim's decision; no real company is live yet.

Recommendation
Approve.
```
