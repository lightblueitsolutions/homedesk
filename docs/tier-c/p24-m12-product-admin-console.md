# Tier C review cards: Product Admin Console (P24-M12)

Ibrahim's console request of 26 Dec 2026, by section 24 of the SaaS standard 8.1. Decisions DL-5600 to DL-5611. One question covers all the cards. Nothing here changes an existing row except the last step of card 03.

The old /platform pages stay until the owner has signed in to the console once; closing them has its own card.

```
TC-P24M12-01  ·  The Product ID is made once and locked
Area: product_identity (migration 20261229000000, DL-5601)

What changes
The database makes one 15-character ID for this product. Nobody can
change, delete or replace it. You read it yourself in Supabase.

What could go wrong
- Losing it: you would read it again in Supabase.
How we guard against it
- It is in no file, email, log or company screen; a test looks for it.

Can it be undone?
Yes. The numbers and rows stay, the console can be switched off.

Recommendation
Approve.
```

```
TC-P24M12-02  ·  Organisation IDs are never used again
Area: tenants, retired_org_ids (20261229000000, DL-5601)

What changes
If a company's row is ever deleted for good, its 10-digit number is
kept on a list and never given to another company. The ID itself was
already locked.

What could go wrong
- Nothing for today's companies: no number changes.
How we guard against it
- Tests try to change, reuse and remove numbers.

Can it be undone?
Yes. The numbers and rows stay, the console can be switched off.

Recommendation
Approve.
```

```
TC-P24M12-03  ·  Every person gets an 8-digit User ID
Area: staff_profiles (20261229000100 and 20261229000900, DL-5601)

What changes
Each person gets a number that never changes and is never reused. They
see it on their own profile, and their admin on the staff page, to read
it to support. People already here get theirs in a last, separate step
with its own pull request.

What could go wrong
- That last step changes existing rows (adds the number, nothing
  else).
How we guard against it
- It lands only after a backup is proven.

Can it be undone?
Yes. The numbers and rows stay, the console can be switched off.

Recommendation
Approve.
```

```
TC-P24M12-04  ·  Subscription terms are kept
Area: subscription_terms (20261229000200, DL-5602)

What changes
Each paid period of a company becomes its own row. "Paid until" is the
end of the last one. You extend by adding a term, never by typing over
an old date. A new term never makes the end date earlier. A company
without an end date gets its running term before older ones, because old
ones alone would stop it.

What could go wrong
- A company with no recorded payment shows "Not set" until its dates
  are given.
How we guard against it
- Terms cannot overlap and stay when a company is removed.

Can it be undone?
Yes. The numbers and rows stay, the console can be switched off.

Recommendation
Approve.
```

```
TC-P24M12-05  ·  Payments say the term, plan and currency
Area: subscription_payments, sms_credit_entries (20261229000200, 20261229000400, DL-5602)

What changes
A payment is still only added, never edited; a wrong one is undone by
a second entry. A message credit top-up can also say the amount and
the reference.

A subscription term entered by mistake can be cancelled with a reason.
It stays on record as cancelled, on the company's page too, and the
company's end date is worked out again; if no term is left, it is what
it was before the first term, or empty if there was none. A company
created with a term keeps at least one. A term with a payment that
still stands cannot be cancelled: reverse the payment first. The
running term cannot be cancelled while a later one waits. Putting an
old term right never stops a company that runs.

What could go wrong
- Someone types a card number as the reference.
How we guard against it
- Anything that looks like a card number is refused. Only a reference
  is kept.

Can it be undone?
Yes. The numbers and rows stay, the console can be switched off.

Recommendation
Approve.
```

```
TC-P24M12-06  ·  Console sign-in in three steps
Area: app_auth.console_*, console_auth (20261229000300, DL-5603, DL-5604)

What changes
Email, Product ID and password on one screen, then the authenticator
code, then a code by email. Its own cookie; it ends after 30 minutes
without use or 8 hours. Five wrong codes end that sign-in or session at
once. No reset link, no "remember me".

What could go wrong
- If email delivery is down, nobody can sign in to the console.
  Companies are not affected.
How we guard against it
- Every wrong part gives the same words. The old pages stay open until
  you have signed in once.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```

```
TC-P24M12-07  ·  Five wrong tries lock the console sign-in
Area: console_failures, console_locks (20261229000300)

What changes
Five failures in 10 minutes lock for 30 minutes and email every
Product Admin. Wrong Product IDs count for the address they come from,
also for unknown emails. Tries during a lock are in the log too.

What could go wrong
- You mistype five times and wait 30 minutes.
How we guard against it
- The email says when and from where; the lock ends by itself.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```

```
TC-P24M12-08  ·  First password and lost phone
Area: console set-up links, backup codes (20261229000300, DL-5603)

What changes
A new Product Admin gets one email. Its link works once, for 24 hours,
sets the password and the authenticator app and shows 10 backup codes
once. Pressing Start uses the link up: only that browser can finish.
It never signs anyone in. A lost phone is solved the same way,
started by another Product Admin or by a reviewed database change.

What could go wrong
- Someone else opens the link first.
How we guard against it
- A newer link ends the older one, every step is logged, and the
  Product ID is still needed to sign in.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```

```
TC-P24M12-09  ·  Console activity
Area: platform_activity_log and the console log (20261229000300, 20261229000400)

What changes
Sign-ins, failures, locks, sign-outs, backup code use and every action
are on one page. A line about a change says what was changed. Nobody
can edit or delete a line.

What could go wrong
- The log grows.
How we guard against it
- It is shown in pages; old lines stay readable.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```

```
TC-P24M12-10  ·  What the console can do and see
Area: console_read, console_action (20261229000400, DL-5600)

What changes
Every old platform action moves here and needs an authenticator code
from the last 5 minutes. No list of a company's staff, customers or
orders. To help one person you type the Organisation ID, their User ID
and a reason; the company sees it. The HomeDesk team page and the
view-only Support sign-in have no place here.

What could go wrong
- Helping someone takes one more question: their User ID.
How we guard against it
- A test runs every old platform function in the console.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```

```
TC-P24M12-11  ·  The console's own address
Area: src/proxy.ts, console-address.ts, next.config.ts (DL-5604)

What changes
The console opens only on its own address. Company pages never open
there, and the console never opens on a company address: both say only
"Not found".

What could go wrong
- A company page would stop opening if the check were wrong.
How we guard against it
- The whole browser suite runs on the company address, and the console
  tests on the console's.

Can it be undone?
Yes, by a new change that takes it out.

Recommendation
Approve.
```
