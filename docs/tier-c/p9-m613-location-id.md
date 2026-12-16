# Tier C review card: location ID and contact email (standard 6.1 §3.3, §3.6)

Decisions: DL-3350 to DL-3352. Migration: 20261212300300_std61_location_id.sql. Tests: 99_std_branch_fields (66, rules updated to the new ID shape), unit tests.

```
TC-P9M613-04  ·  Location IDs up to 15 characters with hyphen and dot
Phase list item: Standard 6.1 §3.3 and §3.6, Tier C (database schema)

What changes
- A location ID can be 1 to 15 capital letters, digits, hyphens and
  dots (for example KOCHI-01), in every company. No ID changes: all
  current IDs already fit.
- Locations that have no contact email get the company's support
  email (or the Super Admin's). Emails already given are untouched.
- HomeDesk's own console says "Locations" instead of "Branches".

What could go wrong
- Someone types an ID like "A.B" that looks odd; it is still unique
  and allowed by the standard.
- A filled-in email may not be the location's own; the Super Admin
  can change it in the location's screen.
How we guard against it
- Uniqueness per company and the "cannot be removed" rules stay.
  Every rule is tested.

Can it be undone?
Yes: the shape can be narrowed again in one step (only if no new
IDs use the wider shape).

Recommendation
Approve.
```
