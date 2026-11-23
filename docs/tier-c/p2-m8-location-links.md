# Tier C review cards: Customer location by link (HomeDesk's own one-time link)

Cards from the location link thread (Ibrahim's messages of 23 Nov 2026: "that link is of ours itself. the customer clicks it and gives location access through the browser and it immediately closes and then the captured point is shared ... to the field"). Decisions: DL-1200 to DL-1214 (DL-1214 records the fixes from the independent review). Tests: 151 new database tests (99_locate_links: rights, code format and hash-only storage, expiry, replay, revoke, switch off, Google Maps link fallback, first-entry links and attaching, hourly limit, pin and map link changes, append-only history, activity log without coordinates, the signed-in read, anonymising, retention, the wrong-code limit per visitor address, two companies); the new tables join the automatic two-company separation and catalogue checks; the whole database suite passes locally. 16 new unit and screen tests. A new browser test sends a link, opens it on an emulated phone with a fixed location, checks the point lands on the job sheet, checks a second open says "already used", and checks another company's Owner and a guessed code get "not found".

```
TC-P2M8-01  ·  New tables for location links and location history
Area: Database schema (two new tables, three new settings, wider value lists)

What changes
location_requests holds one row per link sent: who sent it, for which
order and address, how it was sent (WhatsApp, email or copied), when it
ends, how many saves it allows and the point the customer shared. The
link's code itself is NOT stored, only a one-way fingerprint (SHA-256) of
it. location_changes is the history of an address's exact point: every
change adds a row with who, when, how (customer's phone, Google Maps
link, pin) and the previous point. Company settings get three values:
links on (default on), hours a link works (24, 1 to 168), saves per link
(1, 1 to 5). The address and job "how the location came" lists gain
"customer link" and "pin".

What could go wrong
- One company sees another company's links or history.
- Someone edits or deletes location history.
- Someone reads a link's code from the database and opens it.
How we guard against it
- Both tables have a required company id and row level security; signed
  in users can only read, and only rows for jobs they may see. No direct
  writes from the app at all. The two-company separation tests cover both
  tables automatically. Tested.
- History refuses delete and every update except the erase that
  anonymising a customer does (trusted code only). Tested.
- Only the fingerprint is stored and the fingerprint column is not
  readable by signed-in users. A fingerprint cannot be turned back into a
  working link. Tested.

Can it be undone?
Yes. Tables and columns can be dropped; the address keeps its point.

Recommendation
Approve.
```

```
TC-P2M8-02  ·  The public location page: guessing, replay and expiry
Area: Public page with no sign-in (/l/<code>) and its save (/api/l/<code>)

What changes
The customer opens a link like homedesk.../l/<43 random characters>. No
sign-in. The page asks the phone for its location, saves one point, and
closes itself. If location is blocked it explains how to allow it, or the
customer can paste a Google Maps link instead.

What could go wrong
- Someone guesses or tries many codes and writes a fake location onto a
  real order.
- A forwarded or old link is used again to move the pin.
- A link keeps working forever.
- The page leaks the customer's name, address or order.
How we guard against it
- The code is 32 random bytes (256 bits): guessing one is not practical.
  Codes are checked by format before the database is asked. Tested.
- Wrong codes are counted per visitor address, and saves are limited to
  10 per minute per address on the server. A real code is never
  refused because of the count: many phones share one mobile network
  address, and a 256-bit code cannot be guessed anyway. Tested.
- Each link allows 1 save by default (Owner may set up to 5); after that
  the page says "already used" and nothing is written. Tested.
- A link ends after 24 hours by default (1 to 168), when a new link is
  sent for the same order, when staff press "Stop this link", when staff
  place the pin or paste a Google Maps link themselves (so an old link
  opened later cannot move a staff pin), when its order is cancelled,
  and for good when the company switches the feature off (switching on
  again does not bring old links back). Tested.
- The page shows only the company's trade name and the state of the
  link. No customer name, address, order or number. Tested.
- The page and its save tell search engines not to index or follow it.
- Opening the page (for example by a WhatsApp link preview) does not use
  up the link; only a save does. Tested.
- The page and save functions can be called only by the server, never
  directly by a browser. Tested.

Can it be undone?
Yes. Switching "Location links" off stops every link at once.

Recommendation
Approve.
```

```
TC-P2M8-03  ·  Who may send links and change a location
Area: Permissions (new_link, attach, set_point, revoke, save_settings)

What changes
From an order: anyone who may see the order can send a link, place the
pin, or paste a Google Maps link. From first entry: anyone who records
first entries in that branch can send a link before the order exists; it
is attached to the new order(s) on save. The Owner alone changes the
settings.

What could go wrong
- A verifier or a field person not on the order moves the pin.
- Someone attaches another person's link, or a link from another company,
  to an order.
- A staff member floods customers with links.
How we guard against it
- Checked in the database, not only on the screen: a verifier is refused,
  a field person not on the job gets "not found", the assigned field
  person is allowed, another company's Owner gets "not found". Tested.
- Only the person who made a first-entry link may attach it, only once,
  only before it ends, only to orders that share one address, and only
  to the orders their own first entry made after the link. So a staff
  member cannot open their own link on their own phone and put it on
  an older order to make it look as if the customer's phone gave it.
  Tested.
- If the link does not reach the order (for example the branch was
  changed after sending), the job sheet says "The location link did not
  reach this order. Send a new one." Changing the branch on the form
  drops the link already made.
- At most 30 first-entry links per person per hour. Tested.
- Settings: Owner only. Tested.
- Every link and every change is in the activity log with the verified
  visitor address; coordinates and fingerprints are hidden there. Tested.

Can it be undone?
Yes. A wrong pin is fixed by setting it again; history keeps both.

Recommendation
Approve.
```

```
TC-P2M8-04  ·  The exact point can change after first entry
Area: Address point and history (conflict with DL-321)

What changes
DL-321 locked an order's location after first entry. Ibrahim asked that
"the location can be changed at any point". The order's "how the location
came" and its typed link stay locked as before; the exact point lives on
the address and can change any time, always with a history row (who,
when, how, previous point). The field phone shows the newest point.

What could go wrong
- A later change quietly overwrites a correct location.
- A change to one order moves the pin on another order at the same
  address.
How we guard against it
- Nothing is overwritten without a history row that keeps the previous
  point, whichever way the point moves: the location panel, the
  customer's page, editing the address's Google Maps link or pin code on
  the customer screen, a later first entry that gives the address its
  first map link, or a pending lead's location. Tested for each.
- The point belongs to the address, so every order at that address does
  see the newest point. This is intended (it is the same door) and is
  shown on the history.
- Editing the address text keeps a customer or pin point unless the map
  link or pin code changed. Tested.

Can it be undone?
Yes. Set the old point again from the history.

Recommendation
Approve (this is Ibrahim's own instruction; DL-1204 records it).
```

```
TC-P2M8-05  ·  Privacy: what is shared, kept and erased
Area: Personal data (customer location)

What changes
The page says in plain words: the phone sends one point, once; it is saved
only with the order; location is not followed; nothing else is shared.
The browser asks the customer's permission; HomeDesk never reads location
without it.

What could go wrong
- Points of customers who never placed the order are kept forever.
- Anonymising a customer leaves their location in history.
- Coordinates end up in logs.
How we guard against it
- A point saved on a link that was never attached to an order is erased
  7 days after the link ended (nightly job). Tested.
- Anonymising a customer's address erases every history point for it,
  clears captured points on its links and stops open links. Tested.
- The activity log hides coordinates and fingerprints. HomeDesk's own
  logs print no codes or points. (The hosting platform's request log
  holds the page address, and so the code, for its usual time, as with
  the rating links; a code only works for its link's short life.)

Can it be undone?
The erase cannot (by design). Retention can be lengthened by a later
change.

Recommendation
Approve.
```

```
TC-P2M8-06  ·  First entry: the "Location link" way, and two public routes
Area: First entry save (jobs_create_entry), sign-in gate (src/proxy.ts)

What changes
First entry gets a new "how the location came" choice: Location link
(customer shares from their phone). It needs the link sent before saving.
jobs_create_entry is repeated whole with only the wider list (no other
line changed). The sign-in gate lists two more public paths: /l/<code>
and /api/l/<code>, each only for a 40 to 64 character code.

What could go wrong
- The public paths open other pages without sign-in.
- The first entry save loses an existing rule.
How we guard against it
- The patterns match only those exact paths with a code; everything else
  still needs sign-in. The page and save check the code again on the
  server and in the database.
- The full first entry suite (95 tests) and the whole database suite
  pass unchanged.

Can it be undone?
Yes. Remove the choice and the two patterns.

Recommendation
Approve.
```
