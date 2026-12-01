# P3-M40 Tier C review cards: workspace pipeline, payment stage and rules

Cards from the "Build workspaces with pipelines and rules" thread (Ibrahim, 1 Dec 2026). Not merged.
Decisions: DL-1900 to DL-1909 (DL-1908 and DL-1909 are fixes from the independent review). Migration: 20261204000000_p3_workspace_rules.sql.
Tests: 60 database tests in 99_workspace_rules (two companies, Owner-only rules, every move path,
Pay Later, field cash, completion rule, auto-cancel time), settings server tests (Owner-only
columns refused for a settings manager), 5 screen tests for the workspace page. All earlier
database tests still pass with the migration applied (61 files, plus catalogue, separation and permissions).

```
TC-P3M40-01  ·  Four new workspace rules, changed by the Owner only
Phase list item: Ibrahim's request of 1 Dec 2026 (workspaces, pipelines, rules)
Area: Database, permissions

What changes
Each workspace gets four settings: where payment is collected, whether field
staff may take payment, who may complete orders, and its own pending lead
auto-cancel time. Every one starts as today's behaviour, so nothing changes
until the Owner sets it. Only the Owner can change them. Managers with
"Manage settings" still add, rename and switch workspaces.

What could go wrong
- A manager changes a money rule they should not touch.
- One company changes or reads another company's workspace rules.
- A workspace points its payment stage at another workspace's stage.
How we guard against it
- The database refuses the change from anyone but the Owner (and Super
  admin); the settings server refuses it first.
- Row rules keep each company to its own workspaces; tested with two
  companies.
- The payment stage must be a stage of the same workspace and company.
- A manager cannot put a stage before the payment stage (re-ordering,
  adding a stage in front of it, or showing a hidden one there); only the
  Owner can. Adding stages after it, as the screen does, stays open.

Tested
99_workspace_rules items 1 to 20 and 51 to 60; settings server test "the Owner only".

Can it be undone?
Yes. Setting a rule back to "Same as company" or "Completed" restores
today's behaviour. No data is changed.

Recommendation
Approve.

Try it
Settings, Workspaces, click a workspace name, Payment and Rules tabs.
```

```
TC-P3M40-02  ·  An order cannot pass the payment stage while money is owed
Phase list item: Ibrahim's request "payment collection at which stage"
Area: Money, jobs

What changes
The Owner picks "Collect payment at" for a workspace: Completed (today) or
an earlier working stage such as Ready or Dispatched. An order can reach
that stage unpaid, but cannot move to any later stage until the invoice is
entered (or "No invoice" is marked) and the balance is paid. Pay Later counts
as paid. On hold, Cancelled and moving back are never blocked. The job sheet
shows where payment is collected.

What could go wrong
- An order slips past the payment stage unpaid through some other screen,
  the phone, or an offline replay.
- Orders get stuck because nobody can pay at that stage.
- The payment stage is hidden and the rule silently stops.
How we guard against it
- The check runs inside the database on every stage change, whoever makes
  it; even a direct database change is refused (tested).
- The desk can always record payment or Pay Later at any open stage.
- The payment stage cannot be hidden until another is chosen.

Tested
99_workspace_rules items 21 to 31 (unpaid, part paid, Pay Later, On hold,
direct change, payment panel).

Can it be undone?
Yes. Set "Collect payment at" back to Completed.

Recommendation
Approve. Notes for Ibrahim: Dispatch counts as moving past Ready, so a
workspace that collects at Ready cannot dispatch unpaid orders. That is the
point of an earlier payment stage. Orders on one trip share one bill, so the
whole trip must be paid before any of its orders passes its payment stage.

Try it
Settings, Workspaces, a workspace, Payment: collect at Ready. Make an
order, try to move it past Ready before paying.
```

```
TC-P3M40-03  ·  "Field staff may take payment" per workspace
Phase list item: Ibrahim's requirement 7 (whether drivers may mark payment)
Area: Money, field

What changes
A switch per workspace, on by default. Off means payment there is taken at
the desk only. Field staff and external drivers cannot hold money for those
orders (advance or final, including Pay Later from the phone); the desk
records it as its own. The phone and the job panel no longer offer
"Collect payment" to them there. Loyalty points and refunds stay allowed.
Someone on the job team counts as field staff for that job.
The role permission "Record payments" (DL-013) is unchanged; this only takes
away.

What could go wrong
- Field cash is recorded anyway through another door.
- Refunds or desk payments are blocked by mistake.
How we guard against it
- The check sits in the one money function every payment goes through.
- Tested: field person refused, desk recording field cash refused, desk own
  payment allowed, switched back on works again. Refunds are untouched.

Tested
99_workspace_rules items 32 to 40 and 50.

Can it be undone?
Yes. Switch it back on.

Recommendation
Approve.

Try it
Settings, Workspaces, a workspace, Payment: switch "Field staff may take
payment" off; open one of its orders on a field phone.
```

```
TC-P3M40-04  ·  Who may complete orders, per workspace
Phase list item: DL-012 extended per workspace
Area: Permissions, jobs, money

What changes
"Only the assigned field person may complete" can now be set per
workspace: Same as company (default), Only the assigned field person, or
Anyone whose role allows it. Six existing database functions (move stage,
field completion, dispatch, record payment and the two payment panels)
now read the workspace first, then the company. Their bodies are copied
unchanged apart from that one line.

What could go wrong
- A copied function drifts from its last version and changes other
  behaviour.
- A workspace gives completion to someone whose role does not allow it.
How we guard against it
- The copies were made by a script from each function's latest version
  with one exact text replacement; all 61 earlier database test files pass.
- "Anyone whose role allows it" still checks the role (Move stage or
  Record payments at full scope), exactly as the company switch off does.

Tested
99_workspace_rules items 41 to 46; all earlier jobs, field and money tests.

Can it be undone?
Yes. Set the rule back to Same as company.

Recommendation
Approve.

Try it
Settings, Jobs: switch "Only the assigned field person" on. Then a
workspace's Rules: "Anyone whose role allows it". The desk can complete
that workspace's orders.
```

```
TC-P3M40-05  ·  Pending lead auto-cancel time per workspace
Phase list item: DL-011 extended per workspace
Area: Destructive (automatic cancelling)

What changes
Each workspace can keep the company's daily auto-cancel time or set its
own. The every-minute run uses the workspace's time when there is one.

What could go wrong
- Pending leads are cancelled at the wrong time, or twice.
How we guard against it
- Same run, same locking and repeat safety (DL-1301); only the time it
  compares with changes. Tested with one workspace on its own time and one
  on the company time in the same run.

Tested
99_workspace_rules items 47 to 49; 99_cron_lock_safety unchanged and passing.

Can it be undone?
Yes. Set it back to Same as company. Leads already cancelled stay cancelled
(as today).

Recommendation
Approve.

Try it
Settings, Workspaces, a workspace with Pending leads on, Rules,
auto-cancel time.
```
