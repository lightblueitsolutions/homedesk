# Tier C review card: location ID (standard 6.1 §3.6)

Decisions: DL-3350, DL-3352, DL-5259. Migration: 20261230950150_location_id_shape.sql. Tests: 99_std_branch_fields (68), unit tests.

```
TC-P9M613-04  ·  Location IDs up to 15 characters with hyphen and dot
Phase list item: Standard 6.1 §3.6, Tier C (database schema)

What changes
- A location ID can be 1 to 15 capital letters, digits, hyphens and
  dots (for example KOCHI-01), in every company. It starts with a
  letter or digit. No ID changes: all current IDs already fit.
- "Change format" leaves the company settings. It gave every location a
  new ID, so it would wipe an ID typed by hand. An empty ID still fills
  itself, as before.
- HomeDesk's own console says "Locations" instead of "Branches".

What does not change yet
- Two older locations have no contact email. Filling them in changes
  stored rows, so it comes after the backup has been tried out.

What could go wrong
- Someone types an ID like "A.B" that looks odd; it is still unique.
How we guard against it
- An ID stays unique in the company and cannot be removed. Every rule
  is tested.

Can it be undone?
Yes, as long as no ID uses the wider shape.
```
