# Tier C review card: one Terminology screen (standard 6.1 §3.7, §8.7)

From Ibrahim's answer 2 (12 Dec 2026): every company, new and existing, can change its words from Settings; keep it simple. Decisions: DL-3320, DL-3321. Migration: 20261212300100_std61_terminology.sql. Tests: 9 database tests (99_std61_terminology), unit tests for the screen, the browser test that a new word reaches another person's open screen.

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
- Someone opens Company settings, the Super Admin renames the customer
  word meanwhile, and the first person then saves Company settings with
  the old customer word still loaded.
- A word like "Brand" for a place.
How we guard against it
- Company settings no longer shows the words, and its save re-reads
  the page first in normal use; the window is a few minutes at most.
- The database checks every word (2 to 40 characters, never Brand) and
  that only the Super Admin saves. Tested.

Can it be undone?
Yes: change the word back or press Reset.

Recommendation
Approve.
```
