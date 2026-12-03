# Tier C review cards: Back button, logo link and landing page (Ibrahim, 1 Dec 2026)

Decisions: DL-1930 to DL-1935. Migration: 20261204100000_p3_landing_page.sql. Tests: about 40 database tests (99_landing_page), unit tests that keep the list in step with the menu and the database, and screen tests for Back and the logo.

```
TC-P3M41-01  ·  A fixed list of landing pages, stored on each person's own profile
Phase list item: Ibrahim's request of 1 Dec 2026 (new, outside the phase lists)
Area: Schema

What changes
Each person gets one new setting on their own profile: the screen the
logo and sign-in open. It is a name from a fixed list of 21 screens
(17 office, 4 field), never a free address. Empty means the usual home.
A small shared list of those screens is added to the database.

What could go wrong
- A person is sent to a website outside HomeDesk or a page that does not exist.
- The list drifts from the left menu.
How we guard against it
- The list holds plain on-site paths only and the database refuses anything else.
- A unit test fails the build if any screen's address or permission differs
  from the left menu or from the database list.

Tested
Database tests (list rules, row security on, signed-out refused). Unit tests.

Can it be undone?
Yes, easily: one empty-able column and one reference table.

Recommendation
Approve.
```

```
TC-P3M41-02  ·  Choosing a screen your role may not open is refused, in the database
Phase list item: Ibrahim's request of 1 Dec 2026
Area: Login and permissions

What changes
A person saves their own choice through one database function. It refuses
a name not on the list, a screen of the other portal (office versus field)
and a screen their role has no permission for. It changes only the
person's own landing choice and nothing else. A second function reads it
back and returns nothing when the permission has since been taken away.

What could go wrong
- Someone, including a manager of staff, sets another person's landing page.
- A person keeps landing on a screen after losing permission to it.
- A signed-out visitor calls the functions.
How we guard against it
- The function acts only on the signed-in person's own profile, and a database rule refuses any direct change to the choice (and to the menu colour) by anyone signed in.
- Screens of a module that is switched off are not offered or used.
- The choice is re-checked every time it is used; a lost permission means
  the usual home. The page itself still checks permission as before.
- Signed-out visitors have no right to run either function.

Tested
Database tests: own only, other person untouched, wrong portal, no permission,
permission removed later, clear, Owner, other company sees nothing.

Can it be undone?
Yes, easily.

Recommendation
Approve.
```

```
TC-P3M41-03  ·  Sign-in goes to the chosen landing page
Phase list item: Ibrahim's request of 1 Dec 2026
Area: Login and permissions

What changes
After a successful sign-in (and after the email code step) the person is
taken to their chosen screen instead of always the home screen. Nothing
about passwords, codes, lockout or sessions changes. If the choice cannot
be read, the old behaviour applies (field staff to Field work, others to Home).

What could go wrong
- A sign-in fails or loops because the landing page cannot be read.
- A page outside the sign-in rules is reached.
How we guard against it
- The read happens after the session exists, as the person; any failure
  falls back to the old address.
- The address must match a plain on-site path; the proxy and each page
  check access as before.

Tested
Existing sign-in tests unchanged and passing; unit and database tests above.

Can it be undone?
Yes, easily.

Recommendation
Approve.
```
