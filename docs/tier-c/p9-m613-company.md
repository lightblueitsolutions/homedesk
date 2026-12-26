# Tier C review card: company rules from standard 6.1 §2

Decisions: DL-3341 to DL-3343, DL-5613. Migration: 20261229001000_company_first_location.sql. Tests: 17 database tests (99_std61_company), onboarding tests (99_p4_onboarding, 99_console_doors), unit tests for both onboarding forms and the setup gate, one browser test in the console.

```
TC-P9M613-03  ·  New companies: 120-character names, first location when a company is created, set-up first
Phase list item: Standard 6.1 §2.1, §2.2, §2.3, §2.5, §3.1, Tier C (database schema)

What changes
- Company names are 2 to 120 characters.
- When you create a company in the console (or, until it closes, on the
  old page) you also fill in its first location: address, and if you
  like a name, phone and email. The company is created with that
  location in one step, so its people can work on day one.
- The company is in the country you choose. Before, a Canadian company
  would have been stored as one in the United States (both use +1).
- A new company's support contact starts as its Super Admin, who can
  change it in Settings.
- Until the setup wizard is finished, the Super Admin works only in the
  wizard, its step screens, Settings and their profile. This also holds
  for a company that exists today and has not finished its set-up.

What could go wrong
- A stored company name over 120 characters: the database keeps it and
  checks only new saves until it is shortened.
- An onboarding with a wrong address is refused with a clear message.
- The Super Admin of an existing company that never finished its set-up
  is sent to the wizard at the next sign-in and must finish it first.
  Other people of that company notice nothing.
How we guard against it
- Nothing existing is changed or removed; existing names stay.
  Every rule is tested.

Can it be undone?
Yes: the rules can be loosened again in one step.

Recommendation
Approve.
```
