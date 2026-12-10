# Tier C review cards: Company profile and regional settings (standard v4.1 step 4)

Standard v4.1 §2.3, §2.4 and §3.5, approved for build by Ibrahim on 10 Dec 2026 (message cmsg_018iPxArNKZrka8CPzWioQG16EUNhKEdn85EpoA1mTbaPg). Decisions DL-2340 to DL-2349. Migration: 20261211020000_std_company_profile.sql. Tests: 57 database tests (99_std_company_profile), 3 changed older database tests (catalogue allow-list, admin screens, SMS options), 14 unit tests (formats, email footer), one browser acceptance test (company-profile.spec.ts).

```
TC-P4M54-01  ·  Country, state and format settings for every company
Phase list item: Standard v4.1 step 4 (§2.4)
Area: Schema (company settings, two new reference lists)

What changes
Every company now has a country, an optional state, a time format
(12 or 24 hour), a date format and a number format. HomeDesk keeps
one list of 31 countries (with each one's usual phone code, time
zone, currency and formats) and the state lists for India (36) and
the UAE (7). A new company gets its country from its phone code and
its formats from its country. Demo Healthcare becomes India,
12-hour, DD/MM/YYYY, 1,00,000.00 (exactly what screens show today).

What could go wrong
- A company is created with a phone code that is not on the list.
- A wrong state or format is saved by a direct database call.
- Another company's settings are read or changed.
How we guard against it
- A phone code with no country is refused at creation, never
  guessed (tested). Adding a country is a one-line list change.
- The database itself refuses a state not on the country's list,
  a format not on the fixed list and an unknown country (tested).
- The lists hold no company data; company settings keep the same
  row security; two-company tests pass for every table.

Can it be undone?
Yes, easily: new columns and lists only; nothing existing changes
except the five new values filled in for each company.

Recommendation
Approve. Matches the standard; no screen changes its look until
later steps use the formats.
```

```
TC-P4M54-02  ·  Support contact on Company settings (required)
Phase list item: Standard v4.1 step 4 (§2.3)
Area: Schema, Owner's company settings save

What changes
Company settings gain a Support contact panel: support name,
support email and support number (the company's phone code is
fixed in front). Only the Owner saves them, and they are required
on every save from now on. Once given they can be changed but not
removed. The Owner also picks country, state and the three formats
here; choosing a country fills in its usual formats. Time zone,
phone code and currency stay with HomeDesk support (as today,
DL-183); the screen says so when the chosen country usually differs.
The organisation ID gets a Copy button.

What could go wrong
- An Owner who opens Company settings for another reason cannot
  save until the support contact is filled.
- Someone other than the Owner changes the support contact, which
  is shown to customers in emails.
How we guard against it
- That is the standard's rule (required); the message says exactly
  what is missing.
- Branch managers, reception and other companies' Owners are
  refused on the server and in the database (tested). Every change
  is in the activity log with old and new values (tested).

Can it be undone?
Yes, easily.

Recommendation
Approve.
```

```
TC-P4M54-03  ·  Support contact in the help menu and in emails
Phase list item: Standard v4.1 step 4 (§2.3)
Area: Login emails (footer only), customer location-link emails,
      top bar of desk and phone screens

What changes
A Help button (life-ring) in the top bar of desk and phone screens
shows the company's support name, email (tap to email) and number
(tap to call). Before the Owner adds them it says so, and the Owner
gets a link to add them. Emails HomeDesk sends for a company now end
with "Need help? Contact <name>: <email>, <number>": the sign-in
code email (after a password, on Resend, and the code-only sign-in,
where the lookup runs after the reply) and the customer location-link
email. HomeDesk's own platform emails have no footer.

What could go wrong
- A sign-in email shows another company's support contact.
- Looking up the contact slows or blocks the sign-in code.
How we guard against it
- The lookup goes from the signed-in person to their own company
  only, and only the server can call it (tested: company A person
  gets A's, company B person gets B's, the HomeDesk admin none).
- Any failure sends the code without a footer; the code itself and
  every sign-in rule are unchanged.

Can it be undone?
Yes, easily.

Recommendation
Approve.
```
