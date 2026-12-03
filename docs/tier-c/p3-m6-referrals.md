# Tier C review cards: Referrals and promoter pay (Phase 3 step 6)

Cards from the Phase 3 step 6 thread (milestone P3-M3, Rewards). Decisions: DL-1400 to DL-1417. Tests: 116 database tests (98_referrals: settings and who may change them; promoters, one per person, never deleted; "Referred by" and every refusal (switch off, closed job, not a new customer, self referral, one per customer, inactive promoter, another company); the search by exact mobile; the reward once at Completed with points that expire like earned points; nothing more on a second job; loyalty off; cancelling a waiting referral; promoter pay lines, fixed amount, approve, reject, settle, never changed or deleted; no double pay with the first-entry incentive and its return after a rejection; reading rules and two companies; the server-only door; the activity log), 2 two-connection race checks (two jobs of one new customer completed at the same moment pay once; approve and reject of one line at the same moment), and 8 unit and screen tests.

```
TC-P3M6-01  ·  Referrals: who referred a new customer
Phase list item: 6 (Referral rewards and promoter pay without double pay)
Area: Schema, permissions

What changes
- First entry gets an optional "Referred by": type the referring
  customer's or promoter's mobile, tap the name that comes back. The
  job sheet shows the referral, and lets the desk add it later, until
  the job is Completed.
- Only a NEW customer can be referred: no completed job with a sale
  before, and no referral yet. Only an EXISTING customer (a completed
  job with a sale) can refer, so two new customers cannot refer each
  other (DL-1415). A customer can never refer themself (also not via
  a promoter with their own number). An inactive promoter cannot be
  chosen.
- The search gives back only a name, for an exact mobile number; no
  browsing of customers or promoters. A customer is found only by
  people who may see that customer (field staff: their own customers);
  the job card says "A customer (name hidden)" to others (DL-1416).
- People who manage loyalty settings (the Owner by default) can cancel
  a referral that is still waiting, with a reason. A paid referral is
  never undone.
- Two columns added to referrals: the job the reward was paid on, and
  the cancel reason (who and when).

What could go wrong
- Staff refer a customer who is not new, or refer someone to themself,
  to earn rewards.
- The search is used to look up other people's customers.
- Another company's customer or promoter is used.
How we guard against it
- The database checks every rule above inside the one server door; a
  test tries each refusal.
- The search answers only an exact, valid mobile of the person's own
  company, and only people who make first entries or read loyalty get
  an answer. Tested with another company.
- A referral's people never change once saved; a paid or cancelled
  referral never changes, even for the database owner. Tested.

Can it be undone?
A waiting referral: yes, cancel it with a reason. A paid one: no; the
Owner corrects points with the points correction (step 3).

Recommendation
Approve.
```

```
TC-P3M6-02  ·  Referral reward: points, once, at the first Completed job
Phase list item: 6
Area: Money (points)

What changes
When the new customer's first job WITH A SALE is Completed (any
department), the referral is paid once. A job with "No invoice" (amount
0) pays nothing; the referral waits for the next job (DL-1413):
- the referring customer gets the company's referral points (default
  100) as a points batch that expires like earned points;
- the new customer gets points too, when the company chose "Points";
- the referral is marked rewarded, with the job it was paid on.
Points are given only while loyalty is on (promoter pay still works).
"Voucher" for the new customer: one of the company's vouchers is
recorded on the referral when it is rewarded and shown on the job
card; staff apply it like any voucher (DL-1419, replaces DL-1407).

What could go wrong
- Two jobs of the same new customer are completed at the same moment
  and the reward is paid twice.
- A second or later job pays again.
- Points land while the customer is spending points and the balance is
  wrong.
- A job with no sale, or a sale cut to zero later, still pays.
How we guard against it
- The reward locks the referral first; the second completion waits and
  then finds it already paid. Two-connection race check.
- Each points batch has a fixed request key per referral, so it can be
  written once only. Tested: a second completed job pays nothing.
- Points are added and taken back under the points step's own
  per-customer lock (app.points_lock), and taken back with its own
  reversal (app.points_reverse_batch).
- No sale, no reward; a cut to zero afterwards reverses the referral
  points (points already spent become a debt) and rejects unsettled
  promoter pay (DL-1414). Tested, also spend first and then cut.

Can it be undone?
Points are never deleted (append-only). A sale cut to zero takes them
back automatically; points already spent become a debt (DL-1414).

Recommendation
Approve.
```

```
TC-P3M6-03  ·  Promoter pay lines (new table)
Phase list item: 6
Area: Schema, money (incentives)

What changes
A new table, promoter pay lines: what the company owes a promoter for
one new customer. One line per referral, made when the new customer's
first job is Completed, at the company's promoter pay amount AT THAT
MOMENT (a later change of the setting never changes a line).
It lives like an incentive line: Waiting for approval, then Approved or
Rejected; Approved, then Settled. HomeDesk records it; the company pays
outside HomeDesk.

What could go wrong
- A line is edited, deleted or paid twice.
- A line is changed after it was settled.
How we guard against it
- Nobody can insert, change or delete lines directly (not even the
  server key); only the reward makes them and only the door moves
  their status, forward only. Even the database owner cannot change
  the amount or delete a line. Tested.
- One line per referral (unique). Tested.

Can it be undone?
Before settlement: reject it (with a reason). A settled line never
changes.

Recommendation
Approve.
```

```
TC-P3M6-04  ·  Who approves and settles promoter pay, and who sees it
Phase list item: 6
Area: Permissions, money

What changes
- Approve or reject: the Owner, or people with "Approve incentives"
  for the line's branch (or the staff promoter's chosen approver).
  Mark settled: the Owner, or "Mark incentives settled" for the
  branch. Nobody but the Owner decides or settles their own line.
- Outside promoters' lines always wait for approval. A staff
  promoter's line follows their own "incentive needs approval".
- Reading: the staff promoter sees their own (also under My earnings);
  approvers and settlers see their branches; loyalty settings managers
  see all. Field staff and other companies see nothing.
- New screens: Earnings, Promoter pay; Settings, Referrals and
  promoters.

What could go wrong
- Someone approves their own promoter pay.
- Two people decide the same line at the same moment.
- A line is visible to the wrong people.
How we guard against it
- The same rules as incentive lines, checked in the database. Tested,
  including own-line refusal.
- The door locks the lines first; a second decision waits and is then
  refused ("already decided"). Two-connection race check.
- Read rules tested with field staff, a staff promoter, the branch
  manager and another company.

Can it be undone?
Yes, up to settlement (reject).

Recommendation
Approve.
```

```
TC-P3M6-05  ·  No double pay: promoter pay instead of the first-entry incentive
Phase list item: 6 (assumption 03-6)
Area: Money (incentives)

What changes
When a staff member is the promoter AND the person who made the first
entry of the job the reward is paid on, only the promoter pay is made:
the first-entry incentive rules do not apply to that job for them. The
first-entry line made at Completed is taken back by the system with
the reason "Promoter pay made instead". If the promoter pay is later
rejected, the first-entry incentive comes back automatically.
If the company has no promoter pay amount, nothing changes: the
first-entry person keeps the first-entry incentive. A staff promoter
who did not make the first entry is paid promoter pay, and the
first-entry person keeps theirs.

The incentive calculation of Phase 1 is wrapped, not copied (as the
redo-visit step does), so nothing in it can drift.

What could go wrong
- The person is paid both.
- The person loses both.
- Other incentive rules are affected.
How we guard against it
- Tested all four cases: both roles (promoter pay only), promoter pay
  rejected (first-entry back), different people (both paid), no
  promoter pay set (first-entry kept).
- Only rules with "who earns: first entry" are touched, and only for
  that one job and person.

Can it be undone?
Yes. Rejecting the promoter pay gives the first-entry incentive back.

Recommendation
Approve.
```

```
TC-P3M6-06  ·  Referral settings and promoters list
Phase list item: 6
Area: Settings, compliance (outside people's names and mobiles)

What changes
Settings, Referrals and promoters (people with "Manage loyalty
settings", the Owner by default): Referrals on/off (default off),
points to the referring customer (default 100), reward to the new
customer (None or Points), promoter pay per new customer (empty =
none). Promoters: add a staff member, or an outside person with name
and mobile; switch one off. A promoter is never deleted.

What could go wrong
- Staff change reward amounts.
- Outside people's mobile numbers are seen by everyone.
How we guard against it
- Only loyalty settings managers change settings or promoters; the
  database checks it. Tested.
- The promoters list is read only by loyalty readers (DL-977); the
  first-entry search gives back a name only. Names and mobiles are
  hidden in the activity log.

Can it be undone?
Yes. Settings can be changed back; a promoter can be switched on again.

Recommendation
Approve.
```

```
TC-P3M6-07  ·  Voucher reward for the new customer (follow-up, DL-1419, DL-1462)
Phase list item: 6
Area: Loyalty (vouchers), settings

What changes
Settings, Referrals: "Voucher" can now be chosen as the new customer's
reward. Only a voucher the new customer can really use on a later bill
can be chosen: switched on, still valid, not a single-use coupon, and
open to everyone or to VIP customers (DL-1462). When the referral is
rewarded, that voucher is recorded on the referral and shown on the job
card as "Voucher given". Staff apply it on a later bill like any voucher
(the same as a late-delivery compensation voucher, DL-1431). No code is
generated; the voucher's own dates and limits still apply. The new
customer gets points or a voucher, never both.

What could go wrong
- The voucher given is one the customer can never use: "New customers"
  only (the customer is no longer new after the first job), a
  single-use coupon (no code is issued), "Named customers", or one
  switched off or ended. Staff would read "Voucher given" for a
  discount the bill refuses.
- The sale is cut to zero later and staff still apply the voucher.
- Another company's voucher is chosen.
- The voucher on a rewarded referral is changed later, or a voucher is
  put on a referral that was never rewarded.
- Changing the settings changes vouchers already given.
How we guard against it
- The database accepts only a usable voucher of the company's own
  (switched on, not ended, not a coupon, everyone or VIP), and the
  Settings picker lists only those. Each refused kind is tested.
- If the chosen voucher was switched off or ended by the time of the
  reward, nothing is recorded. Tested.
- After a cut to zero the record stays as history, and the job card
  says "Voucher taken back: the sale was cut to zero. Do not apply it."
  Tested.
- A foreign key ties the voucher to the company. Tested.
- A trigger fills the voucher only on the rewarding update and refuses
  any other change. Tested.
- The voucher is fixed on the referral at the moment of the reward.
  Tested.

Can it be undone?
Yes. The company can switch back to None or Points; vouchers already
given stay recorded as history.

Recommendation
Approve.
```
