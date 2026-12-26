# P22-M4 Tier C review card: Open map for a typed address

Decision: DL-5938. Migration: 20270101920100_m4b_address_place.sql (one function, no row changes).
Tests: 99_m4b_address_place.test.sql, src/modules/jobs/sheet.test.tsx.

```
TC-P22M4-23  ·  The order page knows how exact its address is
Area: Orders

What changes
"Open map" stands on the order page for every address, also a typed one.
For that the page is told whether the place it has is the exact place or
only the middle of the PIN code area. Only people who may see the
address get it, and it says nothing they could not see before.

What could go wrong
- The map opens beside the house, when the words of the address are poor.
How we guard against it
- A map link or an exact place is always used before the words.
```
