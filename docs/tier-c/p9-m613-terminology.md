# Tier C review card: one Terminology screen (standard 6.1 §3.7, §8.7)

From Ibrahim's answer 2 (12 Dec 2026): every company, new and existing, can change its words from Settings; keep it simple. Decisions: DL-3320, DL-3321. Migration: 20261230000600_std61_terminology.sql. Tests: 9 database tests (99_std61_terminology), unit tests for the screen, the browser test that a new word reaches another person's open screen.

```
TC-P9M613-02  ·  Terminology: the company's words on one screen
Phase list item: Standard 6.1 §3.7 and §8.7, Tier C (schema: a new save door; settings screens in the access module)

What changes
Settings > Master Settings > Terminology lists every word a company may
rename: the location word (one and many), the location head, the
customer word (one and many) and the front-desk word, each with its
default and a Reset button. The Super Admin saves them in one step.
The same words used to sit in two places (Company settings and the
location words panel); they now live only here. Nothing else changes:
the words are kept in the same place in the database.

What could go wrong
- A Company settings page that was opened before a rename is saved
  afterwards and puts the old customer word back.
- A word like "Brand" for a place.
How we guard against it
- Company settings no longer sends the words: its save keeps the ones
  in the database at that moment. Tested.
- The database checks every word (2 to 40 characters, never Brand) and
  that only the Super Admin saves. Tested.

Can it be undone?
Yes: change the word back or press Reset.

Recommendation
Approve.
```
