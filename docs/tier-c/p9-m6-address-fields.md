# Tier C review cards: Structured addresses (standard v4.1 step 6)

Standard v4.1 §12.5 (and §2.3 registered address), approved for build by Ibrahim on 10 Dec 2026 (message cmsg_018iPxArNKZrka8CPzWioQG16EUNhKEdn85EpoA1mTbaPg). Decisions DL-2700 to DL-2716 (DL-2711 to DL-2716 fix the independent review's findings). Migration: 20261211200000_std_address_fields.sql. Tests: 54 database tests (99_std_address_fields), one changed older database test (admin screens: branch saves send the parts), 12 unit tests for the shared form and rules, one changed customer screen test.

```
TC-P9M6-01  ·  Addresses split into line 1-3, city, state, country, postal code
Phase list item: Standard v4.1 step 6 (§12.5)
Area: Schema (branches, customer addresses, country list)

What changes
Branch and customer addresses get separate parts: line 1, line 2,
line 3, city, state, country and postal code. The country list now
knows each country's postal code name (PIN code, ZIP code, Postcode)
and pattern, and which countries need a state; state lists are added
for the US, Canada, Australia and Malaysia. The database checks every
address by one rule and writes the old one-line address from the
parts, so slips, field screens and messages show addresses as today.

What could go wrong
- An older part of HomeDesk that still sends one line stops saving.
- A wrong postal code or state is saved by a direct database call.
- The one-line address shown on slips changes in a confusing way.
How we guard against it
- Older one-line senders (booking page, AI connector, import) keep
  working: the line becomes line 1 (tested). A booking-page postal
  code that does not fit is kept in the text, never refused. A one-line
  sender cannot overwrite an address already kept in parts.
- The customer import checks the company country's postal code, not
  only the Indian 6-digit PIN code (tested).
- Moving existing addresses writes nothing to the activity log.
- The database itself refuses a missing line 1 or city, a state not
  on the country's list and a postal code not in the country's form
  (tested for branches, customer addresses and the company).
- The one line is "line 1, line 2, line 3, city, state", the postal
  code beside it as before.

Can it be undone?
Yes: new columns and list values only; the old one-line columns are
kept and still filled.

Recommendation
Approve. It is the standard's address shape, and nothing existing
stops working.
```

```
TC-P9M6-02  ·  Existing addresses moved into line 1, nothing lost
Phase list item: Standard v4.1 step 6 (§12.5)
Area: Existing data (branches, customer addresses)

What changes
Every existing branch and customer address keeps its whole old text,
word for word, as line 1. Its country becomes the company's country
and its postal code the old pin code. The city stays empty until the
address is next edited; the form then says "Saved before addresses
had separate parts. Check line 1 and add the city".

What could go wrong
- Old text is cut or changed.
- Staff cannot save an old address until they add a city.
How we guard against it
- Line 1 takes up to 500 characters for old rows, so nothing is cut;
  a test checks every old row's line 1 equals its old text.
- Asking for the city on the next edit is deliberate: the standard
  requires a city, and guessing one would be wrong.

Can it be undone?
Yes: the old text is still in its original column.

Recommendation
Approve.
```

```
TC-P9M6-03  ·  Saves that take the address parts
Phase list item: Standard v4.1 step 6 (§12.5, §2.3)
Area: Branch save, company settings save, customer create, first entry

What changes
The branch save (Owner and branch manager), the Owner's company
settings save, adding a customer with an address and the first
entry's new address now take the parts through one shared address
form, used on every one of those screens. Company settings gain an
optional Registered address panel: optional until first given, then
it can be changed but not removed. Permissions are unchanged: who
could save before is who can save now.

What could go wrong
- A save is refused for a reason staff do not understand.
- Someone saves another company's address.
- The registered address is removed by mistake.
How we guard against it
- The form checks the same rule before saving and shows the problem
  beside the field ("Give the PIN code in this country's form, for
  example 682001").
- Each save keeps its existing permission and company checks;
  two-company tests pass (tested: another company's branch and
  customer are refused).
- Removing a given registered address is refused (tested).

Can it be undone?
Yes, by an ordinary edit.

Recommendation
Approve.
```

```
TC-P9M6-04  ·  Customer address parts stay private
Phase list item: Standard v4.1 step 6 (§12.5)
Area: Compliance data (customer addresses), activity log

What changes
The new customer address parts follow the same privacy rules as the
old address: only staff who may see the customer read them, the
activity log does not show what the address says, and removing a
customer's personal details empties every part.

What could go wrong
- A customer's street or city shows in the activity log.
- An anonymised customer's city or state is kept.
How we guard against it
- The activity log hides line 1 to 3, city and state, as it hid the
  address text (tested).
- Anonymising empties every part (tested); the row itself stays, as
  before.

Can it be undone?
Yes: a trigger setting.

Recommendation
Approve.
```
