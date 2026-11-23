# P1-M5 Tier C review card: Today board and daily job sheet

Card from the Today board thread (build step 11), for the lead's P1-M5 review pack. Build step 11 is not Tier C in the Playbook (section 3); this one card exists only because the change adds a database migration, which the Tier C check covers. Decisions: DL-150 to DL-153. Tests: 61 database tests (permission matrix, two-company separation, daily sheet rules) and a speed test at 20,000 jobs; 30 unit and screen tests.

```
TC-P1M5-10  ·  Today board and daily job sheet: two database reads and four indexes
Phase list item: Phase 1, item 2 (row level security and separation tests)
Area: Database reads (no table, policy, permission or write changes)

What changes
Two new read-only database functions: the Today board tiles and a
branch's daily job sheet. Both run as the signed-in person, so every row
still passes the existing row level security of its table. Four indexes
make "open jobs", "completed today", "cancelled today" and "jobs of a
branch on a day" fast. Nothing is written, edited or deleted.

What could go wrong
- A tile shows figures to someone not allowed to see them (sales to a
  receptionist, staff cash to a field person).
- One company sees another company's jobs, sales or locations.
- The board becomes slow as jobs pile up.
How we guard against it
- Each tile is worked out only for the people Phase 1 section 12 names,
  using existing permissions (DL-150); for anyone else the tile's data is
  left out, not just hidden on screen. A test checks every built-in role.
- Row level security still applies to every row; a branch the person
  cannot see, or another company's branch, returns nothing. Tested with
  two companies in both directions.
- Speed test with 20,000 jobs: slowest read 64 ms (limit 500 ms).
- Not signed in: both reads are refused.

Tested
61 database tests (88_today) and the 20,000-job speed test (89_today_speed),
plus every existing database test (3,222) still passing.

Can it be undone?
Yes. The two reads and the indexes can be dropped at any time; no data
depends on them.

Recommendation
Approve.
```
