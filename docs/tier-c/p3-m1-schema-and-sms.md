# Tier C review cards: Phase 3 schema and SMS credits (Phase 3 steps 1 and 2)

Cards from the Phase 3 first-milestone thread (P3-M1; Phase 3 sections 3, 16a, 17 and Tier C list items 1 and 2). Decisions: DL-900 to DL-926. Tests: 57 database tests for the schema (97_p3_schema: defaults made with a company, workspace and branch, ids in lists from the same company, records never deleted, append-only records, frozen fields, every table's reads for two companies), 71 database tests for SMS (97_sms: segment counting, filling texts, queueing with and without credits, the 20% alert once per top-up, codes and their limits, the gateway's answer and credits returned, the super admin door and its refusals, the staff status call), the catalogue and permission-matrix tests extended to every Phase 3 table and key, and 22 unit and screen tests.

```
TC-P3M1-01  ·  Phase 3 schema
Phase list item: Phase 3, Tier C item 1 (schema and row level security)
Area: Database structure for every Phase 3 feature

What changes
35 new tables for SMS, points, vouchers, memberships, referrals,
free delivery and compensation, bookings and appointments,
complaints, announcements, pin codes, photo checklists, staff
documents, offline conflicts and retention. No Phase 1 or Phase 2
table is changed. Default settings rows are made with each company,
workspace and branch.

What could go wrong
- A record points at another company's customer, job or branch.
- A settings row goes missing and a feature silently has no rule.
- Points, voucher uses or membership movements are edited or deleted.
- A table is emptied in one go.
How we guard against it
- Every link carries the company in its key, so a record can only
  point inside its own company; lists of ids are checked the same
  way by a trigger. Tested for every list.
- Settings rows are made automatically and cannot be deleted. Tested.
- Points, voucher uses, membership movements, complaint history, read
  receipts, document views and the SMS credit list are append-only:
  change and delete are refused in the database. Tested.
- Emptying any Phase 3 table is refused. Tested.

Can it be undone?
Yes before any company uses Phase 3: the tables are new and empty.

Recommendation
Approve.
```

```
TC-P3M1-02  ·  Phase 3 permissions and read rules
Phase list item: Phase 3, Tier C item 1; section 16a
Area: Permissions, tenant separation, compliance

What changes
Ten new permission keys with default grants per built-in role, and a
read rule on every Phase 3 table. Nobody signed in can write to any
Phase 3 table directly; every change goes through a server-only door.

What could go wrong
- One company reads another's data.
- Staff read things above their role: coupon codes, staff documents,
  SMS balances, customers' points.
- A one-time code is read back by staff.
How we guard against it
- Every read rule starts with "own company only"; tested with two
  companies for every table.
- Coupon codes: voucher managers only. Staff documents and their view
  log: the Owner and those given "View staff documents". SMS numbers:
  the Owner and the super admin. Points and memberships: people who
  see customers in full, or who redeem or sell. Tested per role.
- The code's hash column is not readable by anyone signed in.
- The permission matrix test lists every key for every role.

Can it be undone?
Yes: grants and rules can be changed by a later migration.

Recommendation
Approve.
```

```
TC-P3M1-03  ·  SMS credit ledger and stop at zero
Phase list item: Phase 3, Tier C item 2; section 3.2
Area: Billing (SMS credits)

What changes
Each company has an SMS balance made of an append-only list: top-ups
and corrections by the super admin, used per SMS part, returned when
a message is not sent. At 20% of the last top-up the Owners get one
bell and push. At zero nothing is sent.

What could go wrong
- The balance goes below zero, or does not match its entries.
- A double click adds credits twice.
- Credits are taken for an SMS that was never sent.
- The low alert repeats on every SMS, or never fires.
How we guard against it
- The balance changes only through an entry, in the same save; below
  zero is refused in the database. Tested.
- Every top-up and correction carries a request key; a repeat returns
  the first entry. Tested.
- A message the gateway refuses (or no gateway set up) gets a
  "returned" entry once, however often the answer arrives. Tested.
- The alert fires once when crossing 20%, and the next top-up resets
  it. Tested.

Can it be undone?
A wrong entry is corrected by a new entry with a note; nothing is
edited or deleted.

Recommendation
Approve.
```

```
TC-P3M1-04  ·  One-time codes by SMS
Phase list item: Phase 3, Tier C items 2 and 10 (the shared code part)
Area: Security (customer codes for points, booking, cancel, mobile change)

What changes
A shared way to send and check a 6-digit code, used by later steps.

What could go wrong
- A code is guessed by trying many numbers.
- Someone floods a mobile with codes and burns credits.
- A code is read by staff or reused.
How we guard against it
- 5 tries, then the code is dead; valid 10 minutes; used once. Tested.
  Each try is checked in its own step and saved for good before the
  action runs, so a failed action can never undo a wrong try (tested
  with two connections: 8 wrong tries, each followed by a failed
  action, still kill the code after 5).
- A code works only for the customer or job it was sent for. Tested.
- At most 3 codes per number and purpose in 15 minutes, and 30 seconds
  between two. Tested. A lock per number stops two requests racing
  past the limit (tested with two connections).
- Only a one-way hash is stored; the Owner's list shows the code
  hidden. Codes are made from a secure random source.

Can it be undone?
Yes: limits can be tightened by a later migration.

Recommendation
Approve.
```

```
TC-P3M1-05  ·  Super admin SMS door and registered texts
Phase list item: Phase 3, Tier C item 2; section 3.1
Area: Billing, platform administration

What changes
Super admin screens: add credits and correct entries per company, and
keep the list of DLT-registered texts. One database door does all
four actions and checks the super admin's live session.

What could go wrong
- A company's staff add credits to themselves.
- A text is changed after registration and the operator blocks it.
- Two texts for the same kind and language are on at once.
How we guard against it
- The door is server-only and refuses anyone but a super admin's live
  session; staff have no write right on any SMS table. Tested.
- A text's words and DLT id never change once added (refused in the
  database); adding a new one switches the old one off. Tested.
- A unique rule allows one switched-on text per kind and language.

Can it be undone?
Credits: by a correction. Texts: switch the old one back on.

Recommendation
Approve.
```

```
TC-P3M1-06  ·  SMS gateway adapter
Phase list item: Phase 3, Tier C item 2; section 3.1
Area: Outside service (SMS gateway), secrets

What changes
The server sends a queued SMS through the gateway (MSG91, behind one
adapter) and records its answer. Nothing is sent until the key and
sender header are set on the hosting platform.

What could go wrong
- The gateway key leaks to a browser or into git.
- A code appears in logs.
- A slow gateway hangs the screen.
How we guard against it
- The key is read only on the server, from hosting settings; the
  secrets check runs in CI.
- The text is never logged.
- The call gives up after 10 seconds and the credits come back.
  Tested with a refused and an unreachable gateway.

Can it be undone?
Yes: set SMS_PROVIDER to none to stop sending at once.

Recommendation
Approve.
```
