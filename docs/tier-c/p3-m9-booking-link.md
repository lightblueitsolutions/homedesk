# P3-M9 Tier C review cards: booking link and Appointments add-on

Cards from the Phase 3 step 9 thread (Phase 3 section 9, Tier C list item 8). Not merged.
Decisions: DL-1440 to DL-1458. Migrations: 20261201300000 and 20261201300100.
Tests: 106 database tests in 99_booking, 3 two-connection race checks (races 16 to 18), unit and screen tests for the shape checks and the screens.

```
TC-P3M9-01  ·  Booking tables, the private session store and who can read them
Phase list item: Phase 3, item 8 (booking link)
Area: Database

What changes
Two company switches, both off by default: "Booking link" and "Appointments
add-on". A job can now come from the booking link (order source "Booking
link"), and such a job has no first-entry person; every other job still must
have one. Customer sessions and the abuse counters live in a separate,
closed store that no signed-in user, and no browser, can read. Only the
server's own functions use it. A cancelled job frees its time slot by itself,
and a freed slot can never be taken back or moved.

What could go wrong
- A staff member of one company reads another company's booking links,
  requests or slots.
- Someone reads the session store and takes over a customer's session.
- A job from another source slips in with no first-entry person.
How we guard against it
- Every new table keeps the read rules of its company; two-company tests
  check company B sees nothing of company A (calendar, settings, slots).
- Sessions keep only a scrambled copy (SHA-256) of the token; the store is
  closed to every role except the server's.
- A database check allows an empty first-entry person only with order source
  "Booking link".

Tested
99_booking: rights on every function, the closed store, two companies.

Can it be undone?
Yes. The switches are off by default; the tables hold nothing until used.

Recommendation
Approve.

Try it
Settings, Orders, Booking link and appointments.
```

```
TC-P3M9-02  ·  Customers prove their number with a one-time code
Phase list item: Phase 3, item 8
Area: Public sign-in

What changes
On the branch's link, a customer types their mobile number, gets a 6-digit
code by SMS and types it. Only then do they see their own name, saved
addresses and recent requests ("Book again"). The code goes through the SMS
credit ledger of step 2 (one credit). The code is checked in one server call
that is saved for good, and used in a second call that opens a 30-minute
session. The session token (32 random bytes) goes into a cookie the page
cannot read, sent only to that link's own routes.
Until the SMS gateway is set up on the server, NO code is sent and no credit
is taken: the page shows "Please call us to book" with the branch phone. The
same happens when the company has no credits or no registered SMS text.

What could go wrong
- Someone books in another person's name.
- Someone sees another customer's addresses.
- Someone guesses a session token or reuses a code.
How we guard against it
- No code, no details: the page before the code shows only the trade name,
  phone, workspaces and dates, never a name or address (tested key by key).
- A wrong try counts even if the next step fails; 5 wrong tries end the code;
  a code works once.
- Tokens are 32 random bytes; only their scrambled copy is kept.
- "Make a new link" ends every open session of the old link at once.

Tested
99_booking: page states, codes, wrong tries, session hash, 30 minutes, the
customer's own details only, another company's address refused.

Can it be undone?
Yes. Switch the link off; sessions end within 30 minutes or at once with a
new link.

Recommendation
Approve.

Try it
Switch the link on for a branch and open its link on a phone. Without the SMS
gateway it shows "Please call us to book".
```

```
TC-P3M9-03  ·  Limits against misuse and guessing links
Phase list item: Phase 3, item 8
Area: Abuse protection

What changes
- Requests per mobile per day: set per branch (1 to 20, default 3).
- Codes to one number: at most 6 a day, from any address (review fix),
  besides step 2's 3 every 15 minutes and one every 30 seconds.
- From one internet address: 20 wrong links an hour (then even a right link
  shows "not found"), 5 codes an hour, 20 code checks an hour. A phone's
  newer (IPv6) address counts by its whole block (/64), because one
  connection can hold millions of addresses (review fix). Visitors whose
  address is unknown share one count.
- Per link: 200 codes a day, then "Please call".
- A hidden field that only robots fill: they get "sent" and nothing is sent.
- The server also allows at most 30 calls a minute from one address (or
  IPv6 block).
Links are 43 random characters, so they cannot be guessed. A wrong or
malformed link shows "Link not found". A real link that is switched off
shows "Booking is closed" with the trade name.

What could go wrong
- A robot burns the company's SMS credits or floods someone's phone.
- Someone tries link after link to find companies.
- A real customer is blocked by a shared office connection.
How we guard against it
- The limits above, all in the database so every server copy shares them.
- One phone number gets at most 6 codes a day, whatever address asks.
- What the limits do NOT stop: a determined attacker with many different
  connections can still use up to 200 codes a day per link (200 credits).
  After that the link shows "Please call" for the rest of the day. The
  Cloudflare Turnstile item on the pre-pilot list closes this. It is free,
  but it needs an account, which Ibrahim decides on (DL-1443).

Tested
99_booking: lockout after 20 wrong links, 5 codes per address and per IPv6
block, 6 codes a day per number, the daily mobile limit, the link's daily cap.

Can it be undone?
Yes. The numbers are in one place in the database.

Recommendation
Approve. Ibrahim may want Turnstile before go-live (pre-pilot list).

Try it
Ask for a code six times in an hour from one phone.
```

```
TC-P3M9-04  ·  A booking becomes a job with no first-entry person
Phase list item: Phase 3, item 8
Area: Jobs

What changes
A request becomes a job in the queue with source "Booking link". If the
workspace uses pending leads, it is a pending lead (the usual live timer and
alert); otherwise it starts at "New". A new customer is added with their
name; a new address with a pin code is checked against the branch's pin
codes ("We do not serve this area yet"). "Use my current location" saves a
map link, so the address gets its map point like any other. The watchers of
the branch get a notification. Sending the same request twice makes one job.

What could go wrong
- Spam jobs flood the queue.
- A request lands in another company or branch.
- A job is made but its slot fails, leaving half a booking.
How we guard against it
- The link decides the company and branch; nothing from the page can change
  them. A whole request is undone if any part fails (tested: a full slot
  leaves no job behind).
- The daily limit per mobile and the code step (card 03).

Tested
99_booking and race checks 17 and 18 (two at once at the daily limit: one
accepted; a double tap: one job).

Can it be undone?
Yes. Booking-link jobs are ordinary jobs; staff cancel them as usual.

Recommendation
Approve.

Try it
Send a request, then find it in the queue with source "Booking link".
```

```
TC-P3M9-05  ·  Appointments: time slots per workspace per branch
Phase list item: Phase 3, item 8 (Appointments add-on)
Area: Appointments

What changes
With the add-on on, each branch chooses per workspace: slot length (10 to 480
minutes), jobs per slot (1 to 100) and how many days ahead. Slots follow the
branch's opening hours; holidays are closed; past times are not offered.
Full slots are not shown. The customer must pick a time when slots are on.
Staff see an Appointments week view and, on the job sheet, can book another
free slot or free it. Cancelling a job frees its slot.

What could go wrong
- Two customers take the last place in a slot at the same moment.
- A freed slot comes back and double-books.
How we guard against it
- Each slot takes a lock, so two requests run one after the other; the second
  hears "That time was just taken" (race check 16).
- A freed slot can never be taken back or moved (database rule, tested).
- A customer's slot must be on the day they asked for, inside the booking
  window, and only slots inside the window are listed (review fix).
- After the slot length changes, a booking still fills every new slot it
  overlaps, so nothing is double-booked (review fix).

Tested
99_booking (slots, full, hidden, rollback, calendar, two companies) and race
check 16.

Can it be undone?
Yes. Switch slots off per workspace or the add-on off for the company.

Recommendation
Approve.

Try it
Switch the add-on on, set 60-minute slots with 1 job each, and book the same
time from two phones.
```

```
TC-P3M9-06  ·  Who may change the booking settings and slots
Phase list item: Phase 3, item 8
Area: Permissions

What changes
- The two company switches: the Owner only.
- Each branch's link (on or off, workspaces, days ahead, daily limit, new
  link) and its slot settings: anyone with "Manage settings" for that branch
  (the Owner by default).
- Booking or freeing a job's slot: anyone who may create first entries or
  move stages, for jobs they can see that are still open.
- The Appointments page: anyone who can see the queue, for their branches.
Every change is checked by the server and again by the database, and written
to the activity log.

What could go wrong
- A branch manager changes another branch's link, or another company's.
How we guard against it
- Branch and company checks in the database; tested with a manager, the
  Owner and company B.

Tested
99_booking: not_allowed, branch_invalid, two companies.

Can it be undone?
Yes.

Recommendation
Approve.

Try it
Sign in as a branch manager and open Settings, Booking link and appointments.
```
