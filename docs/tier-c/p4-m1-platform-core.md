# Tier C review cards: Platform core (Phase 4 steps 1 and 2)

Cards from the first Phase 4 thread (P4-M1; Phase 4 sections 3.2, 6 and 7, Tier C list items 1 and 2): the plan and subscription schema with row level security, the Super admin console and the view-only Support role. Decisions: DL-1500 to DL-1516. Tests: 100 database tests (99_p4_platform: plans and modules, subscriptions, overrides and state history, append-only payments and reversals, SMS prices, the two roles, Support reading exactly what the Super admin reads in every company table, Support refused by every write and door, Owners refused by every platform function, adding people, set-up links, last Super admin, switched-off accounts, the shape of every Support twin and a tightened rule taking effect after a re-run), the catalogue and separation tests extended to every new table, two new two-connection race tests (58 race checks in all) and unit and browser tests for the screens and the new route.

Not in this step (later Phase 4 steps): changing plans, overrides and branch limits (step 6), changing states and recording payments (step 7), setting SMS prices (step 8). This step adds the database rules for them and shows them; it adds no door that changes them.

```
TC-P4M1-01  ·  Plans and modules
Phase list item: Phase 4, Tier C item 1 (schema and row level security)
Area: plans, plan_modules (platform lists, no company)

What changes
Three plans (Core, Growth, Full) and which of twelve modules each
includes. Prices, branches included and extra branch prices are
empty ("Not set") until Ibrahim sets them. Eight modules can never
be switched off.

What could go wrong
- A made-up price gets charged.
- A company loses a module it cannot work without.
- A company user changes a plan.
How we guard against it
- No price is stored; screens say "Not set" (DL-1503).
- The database refuses switching off a required module. Tested.
- Platform users read the plans; nobody signed in can write them
  directly. Tested.

Can it be undone?
Yes: nothing is deleted; a plan is marked inactive, never removed.

Recommendation
Approve.
```

```
TC-P4M1-02  ·  Subscriptions and state history
Phase list item: Phase 4, Tier C item 1
Area: tenant_subscriptions, tenant_module_overrides,
      tenant_status_history

What changes
One subscription per company (plan, cycle, allowed branches, paid
until, state, Appointments add-on, a plan change waiting for a
date) and one module override row per module. Every existing
company gets the Full plan, Active, with its current branch count,
so nothing changes for anyone today (DL-1504). Every state change
writes a history row with reason and who.

What could go wrong
- One company reads another's subscription.
- A state change leaves no trace.
- A removed company comes back.
How we guard against it
- A company's Owner reads only their own; tested with two
  companies. No direct writes for anyone.
- The history row is written by the database itself and cannot be
  edited or deleted. Tested.
- Removed is final; the database refuses leaving it. Tested.

Can it be undone?
Yes: rows are never deleted.

Recommendation
Approve.
```

```
TC-P4M1-03  ·  Subscription payments and SMS prices (money records)
Phase list item: Phase 4, Tier C item 1
Area: subscription_payments, sms_price, sms_price_defaults

What changes
Payments are append-only; a correction is a reversal of the full
amount pointing at the payment, once per payment, in the same
company. SMS price per company and the platform default are
append-only lists, newest wins; the default is "Not set".

What could go wrong
- A payment is edited or deleted after the fact.
- A payment is reversed twice, partly, or from another company.
- A double tap records a payment twice.
How we guard against it
- Edit and delete are refused by the database. Tested.
- Full amount, once, same company, payments only: refused
  otherwise. Tested.
- Each entry has a unique request key.

Can it be undone?
A wrong entry is undone by a reversal; nothing is deleted.

Recommendation
Approve.
```

```
TC-P4M1-04  ·  Support reads and company separation
Phase list item: Phase 4, Tier C item 1 (row level security)
Area: every company table

What changes
Every read rule that lets the Super admin read a table gets a
read-only twin for Support (123 rules made by one function), built
as "is Support AND (the source rule)". The function re-syncs: it
drops its old twins and builds them again from the rules as they
are now. The
company page shows a read-only summary of the company's own data.
There is no log of which company a platform user looked at
(accepted risk, Phase 4 section 3.2).

What could go wrong
- Support (or the twin rules) lets one company see another.
- A new table later forgets Support or gives Support too much.
How we guard against it
- Each twin starts with "is Support AND", so it is false for every
  company user; a later tightening of a company rule takes effect
  after the re-run. Tested (shape of every twin, and a tightened
  customer rule probed with field staff and the Owner).
- The separation test still checks both companies in every table;
  Support sees exactly what the Super admin sees. Tested.
- One twin per rule and no leftovers. Tested. Migrations landing
  later with older numbers: a re-run migration after each merge
  (DL-1508); until then Support sees less, never more.

Can it be undone?
Yes: dropping the twin rules returns to today.

Recommendation
Approve.
```

```
TC-P4M1-05  ·  Platform roles and sign-in
Phase list item: Phase 4, Tier C item 2 (platform sign-in and roles)
Area: platform_admins, is_super_admin, my_access

What changes
Platform users have a role: Super admin or Support. "Super admin"
now also means "not switched off". They sign in separately at
/platform/sign-in with username and password, as today.

What could go wrong
- A switched-off person keeps using the console.
- The platform is left with no Super admin.
- Support acts as a Super admin.
How we guard against it
- Switching off ends their sessions and links; every door re-checks
  the role in the database. Tested.
- No self change; the last Super admin cannot be switched off or
  made Support; two at once leaves one. Tested with two connections.
- Every Super admin check in the database and on the server now
  checks the role. Tested.

Can it be undone?
Yes: a switched-off person can be switched on again.

Recommendation
Approve.
```

```
TC-P4M1-06  ·  Support is view only
Phase list item: Phase 4, Tier C item 2
Area: platform screens, server routes, database doors

What changes
Support sees the company list, each company page, plans and SMS
credits, with every change button hidden. Platform users, SMS texts
and company settings changes are Super admin only.

What could go wrong
- Support changes or downloads something by calling the server or
  database directly.
How we guard against it
- No write rule and no door accepts Support; tested on every
  company table and every platform door. Server routes check the
  role (unit tests). Nothing on the platform offers a download.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P4M1-07  ·  Company users never reach platform functions
Phase list item: Phase 4, Tier C item 2
Area: platform functions, page guard

What changes
Every new platform function refuses anyone who is not a platform
user (and the people functions anyone who is not a Super admin).
The page guard now lets platform accounts reach the staff account
buttons on a company page, which it wrongly blocked (DL-1514); the
route still allows only the Super admin or that company's Owner.

What could go wrong
- A company Owner calls a platform function.
- The guard change lets someone new in.
How we guard against it
- Owners of both test companies are refused by every platform
  function and see no platform rows. Tested.
- The route checks Super admin or Owner of that company; Support
  is refused. Unit tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P4M1-08  ·  Adding platform users and set-up links
Phase list item: Phase 4, Tier C item 2
Area: platform_user_action, platform set-up links,
      platform_activity_log

What changes
The Super admin adds a person (name, username, email, role); a
set-up link valid 24 hours is shown once to copy or email. Make
Support / Make Super admin, New link, Switch off and Switch on.
Every action is recorded with who and the visitor address.

What could go wrong
- A link is used twice, after 24 hours, or after a new one.
- The typed email becomes a sign-in address someone can misuse.
- An action leaves no trace.
How we guard against it
- Links are stored only as a hash; used, expired or replaced links
  are refused; two uses at once: one wins. Tested with two
  connections.
- The sign-in account uses a hidden random address; the typed email
  is only for sending the link.
- The activity log is append-only and Super admin only. Tested.
- New link on another Super admin resets their password until
  they use the link; sign-in still needs their own email code, so
  it is not a takeover, and it is logged.

Can it be undone?
Yes: a person can be switched off; nothing is deleted.

Recommendation
Approve.
```
