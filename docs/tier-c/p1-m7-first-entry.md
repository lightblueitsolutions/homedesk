# P1-M7 Tier C review cards: first entry, delivery slip, pending lead card, light menu

Cards from the first entry follow-up thread (Ibrahim's message of 23 Nov 2026, 04:13 UTC). Decisions: DL-320 to DL-327. Migration: `supabase/migrations/20261124500000_p1_first_entry_followup.sql`. Tests: 85 database tests in `supabase/tests/database/90_first_entry.test.sql` (plus the two-company separation suite, which now covers the two new tables), 10 new unit and screen tests.

```
TC-P1M7-01  ·  Several people under one mobile number
Phase list item: none (Ibrahim's request of 23 Nov 2026)
Area: Database schema, customers, tenant separation

What changes
A new list of people under a customer (name, optional relation). A job
can name one of them; a job that names nobody is for the number holder.
Still one customer, one wallet and one history per mobile number.

What could go wrong
- A job points at a person from another customer or another company.
- Staff add or change people outside the first entry.
- An anonymised customer's family names stay behind.
How we guard against it
- The database refuses a job whose person is not listed under that job's
  own customer, even from trusted code (tested), and every link carries
  the company id (another company's person: refused, tested).
- Staff have read access only; people are added only by the first entry.
- Anonymise clears the names (tested); merge moves them with the customer.
- Separation tests run on the new table for every role, both directions.

Recommendation: Approve.
```

```
TC-P1M7-02  ·  Location fixed at first entry
Phase list item: none (Ibrahim's request of 23 Nov 2026)
Area: Compliance data (location), database schema

What changes
Each job keeps how its location came (Google Maps link, WhatsApp, typed,
not given) and the link itself. They can be given only while the first
entry is being made, or until a pending lead is accepted; after that the
database refuses any change. The field app opens the job's own link.

What could go wrong
- A link is added or changed later and the driver goes to the wrong place.
- The link (a home location) leaks into the activity log.
- Anonymise leaves locations behind.
How we guard against it
- A database rule refuses every later change, for everyone (tested).
- The activity log records only that the link changed, never the link.
- Anonymise clears every job link of the customer (tested).
- Only Google Maps links are accepted (same list as addresses).

Recommendation: Approve.
```

```
TC-P1M7-03  ·  Company cancel reasons
Phase list item: none (Ibrahim's request of 23 Nov 2026)
Area: Database schema, permissions, cancellation

What changes
Each company keeps its own cancel reasons (eight to start). Cancelling a
job or a pending lead asks for one, plus an explanation where required.
The list is changed by the Owner only, through the server.

What could go wrong
- Someone other than the Owner changes the list.
- A job is cancelled with another company's reason.
- The approval flow loses the reason, or a rejected request keeps it.
How we guard against it
- Owner check on the server and in the database (tested); no direct
  write right on the list (tested).
- Reasons are looked up inside the person's own company only (tested).
- Request, approve and reject paths all tested; reasons are never
  deleted, so old cancels keep theirs.

Recommendation: Approve.
```

```
TC-P1M7-04  ·  Light left menu, per person
Phase list item: none (Ibrahim's request of 23 Nov 2026)
Area: Staff profiles (one new setting)

What changes
Each person can switch their own left menu to a light colour on My
profile. Saved on their own profile; changes nothing else.

What could go wrong
- Someone changes another person's profile through it.
How we guard against it
- The one database function changes only the signed-in person's own
  menu colour, and only to dark or light (tested). Signed-out visitors
  cannot call it.

Recommendation: Approve.
```

```
TC-P1M7-05  ·  Workspace home and job reads now carry the number, the person and the location type
Phase list item: none (Ibrahim's request of 23 Nov 2026)
Area: Database reads, delivery slip

What changes
The workspace home read adds the customer's mobile (for the large dial
number on pending leads), the person's name and how the location came.
The job sheet read adds the person, the company's cancel reason and the
external driver's name. A new printable delivery slip shows these and
whether to collect money.

What could go wrong
- Someone sees a mobile number they could not see before.
- Money status shows to someone who may not see the job.
How we guard against it
- Both reads still run as the signed-in person: row level security
  decides every row, as before. Anyone who sees the queue could already
  open the job sheet with the number (DL-323).
- The slip reads the money panel through its own job-visibility check.

Recommendation: Approve.
```
