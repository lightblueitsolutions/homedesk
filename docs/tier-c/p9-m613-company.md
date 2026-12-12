# Tier C review card: company rules from standard 6.1 §2

Decisions: DL-3340 to DL-3343. Migration: 20261212300200_std61_company.sql. Tests: 17 database tests (99_std61_company), onboarding tests (99_p4_onboarding, 32), unit tests for the onboarding form and the setup gate.

```
TC-P9M613-03  ·  New companies: plain IDs, 120-character names, first location at onboarding
Phase list item: Standard 6.1 §2.1, §2.2, §2.3, §2.5, §3.1, Tier C (database schema)

What changes
- A new company's 10-digit organisation ID is never a "fancy" number
  (like 1111, 1234 or a mirrored number).
- Company names are 2 to 120 characters.
- When HomeDesk staff onboard a company they also fill in its first
  location (name, address, phone, email). The company is created with
  that location in one step, so its people can work on day one.
- A new company's support contact starts as its Super Admin, who can
  change it in Settings.
- Until the setup wizard is finished, the Super Admin works only in the
  wizard, its step screens, Settings and their profile.

What could go wrong
- A stored company name over 120 characters: the database keeps it and
  checks only new saves until it is shortened.
- An onboarding with a wrong address is refused with a clear message.
How we guard against it
- Nothing existing is changed or removed; existing IDs and names stay.
  Every rule is tested.

Can it be undone?
Yes: the rules can be loosened again in one step.

Recommendation
Approve.
```
