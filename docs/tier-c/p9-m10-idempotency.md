# Tier C review cards: Every save happens once (SaaS standard v4.1 step 10, section 1.3)

Cards from P9-M10 (standard v4.1 step 10, approved by Ibrahim on 10 Dec 2026). Decisions: DL-2400 to DL-2413. Migration: 20261211030000_std_request_keys.sql. Tests: 63 database tests (99_request_keys), race 26 (the same first entry sent twice at the same moment saves once), the catalogue, separation and permission gates, and unit tests for every screen that saves.

```
TC-P9M10-01  ·  The one-time key record
Phase list item: Standard v4.1 section 1.3, Tier C (schema)
Area: public.request_keys, app.request_key_find, app.request_key_save

What changes
A new list where the database notes each save's one-time key, who
pressed it, what it was for and the record numbers and states of the
answer it gave. It can never be changed or removed.

What could go wrong
- One company sees another company's saves.
- Someone reads another person's saves.
- A customer's name, mobile, address or notes stay here after the
  customer is anonymised or cleaned up.
How we guard against it
- Every row carries the company; the separation tests run on it.
  Tested.
- A person sees only their own rows; the Owner sees the company's;
  nobody can add, change or remove rows directly. Tested.
- Names, mobiles, addresses, notes, reasons, links and codes are
  dropped before anything is stored; only numbers, states, amounts,
  dates and yes/no values are kept. Tested.

Can it be undone?
Yes: the list only records; removing it later changes no business
record.

Recommendation
Approve.
```

```
TC-P9M10-02  ·  Every save happens once
Phase list item: Standard v4.1 section 1.3, Tier C (all modules)
Area: public.keyed_action, every save screen and server action

What changes
Every button that saves (orders, leads, customers, staff access,
settings, vouchers, points, memberships, complaints, documents and
the rest) now sends a key made once per press. If the same press
arrives twice (double tap, slow network, retry), the second one
gets the first answer's record numbers and states and writes
nothing.

What could go wrong
- A real second save is wrongly treated as a repeat.
- A key is used by someone else to read another person's answer.
- Money behaves differently.
How we guard against it
- A new press always gets a new key; the key is kept only until an
  answer arrives. Tested.
- A key belongs to one person and one action; anything else is
  refused. Tested.
- Payments, cash and Pay Later keep their own keys exactly as
  before (unchanged). Tested by their existing tests.

Can it be undone?
Yes: a code change; no record is changed by it.

Recommendation
Approve.
```

```
TC-P9M10-03  ·  Settings and customer saves as the signed-in person
Phase list item: Standard v4.1 section 1.3, Tier C (permissions)
Area: public.keyed_write, public.keyed_rpc

What changes
Settings screens and customer screens save through two new doors
that add the one-time key. They run as the person signed in, so
the same permission rules as before decide what is allowed.

What could go wrong
- The new door lets someone change a list they could not change
  before, or a column they should not touch.
How we guard against it
- Only a fixed list of tables and actions is accepted; the record
  number and the "created" details can never be set, the company
  never changed, and only workspaces can be changed all at once.
  Tested.
- The person's own permissions still apply to every row; a field
  person is still refused. Tested.

Can it be undone?
Yes: a code change.

Recommendation
Approve.
```

```
TC-P9M10-04  ·  Links and codes are never stored
Phase list item: Standard v4.1 section 1.3, Tier C (security)
Area: app.request_key_secret_answer

What changes
Saves whose answer is a secret (location links, booking codes,
tracking and rating links, wallet share links, document openings,
mobile codes, the assistant link) keep no copy of the answer. A repeat of such a
press is refused with "already done" instead of showing the link
again.

What could go wrong
- A secret link or code is kept in a second place.
How we guard against it
- These answers are written as empty. Tested.

Can it be undone?
Yes: a code change.

Recommendation
Approve.
```
