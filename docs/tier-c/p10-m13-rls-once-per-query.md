# Tier C review card: read rules worked out once per query, one read rule per table (standard 6.1 §13.2, §13.3 A3-A5, B6, C9)

Decisions: DL-3610 to DL-3616. Migration: 20261212600100_std13_rls_once_per_query.sql. Tests: 99_rls_once_per_query (12 tests: every rewritten rule compared with its old text row by row, for every seeded person in both companies, Super admin, Support and signed out, in normal and AI-assistant sessions, with grants changed many ways), 99_p4_platform (Support reads), and the full separation and permission suites.

```
TC-P10M13-02  ·  Faster access rules, same access
Standard: 6.1 §13.2 [NN], §13.3 A3, A4, A5, B6, C9
Area: 29 access rules on 23 tables (customers' notes, flags, people,
      addresses, attachments, staff, staff documents and photos, jobs,
      payments, reports, location requests), Support's read access on
      135 tables, three new "list" helpers

What changes
29 access rules asked a question once per row ("may this person see this
customer / this staff member / this branch?"). They now work out the
list once per query and compare each row with it. Support's read-only
access used to be a second rule on 135 tables, so every row was checked
twice; it is now part of the one read rule. Two demo tables had two
read rules each; now one.

What could go wrong
- Someone sees a record they could not see before, or loses access to
  one they could.
How we guard against it
- A test compares every changed rule with its old text, row by row,
  for every person in both test companies, platform staff and signed-out
  visitors, in normal and AI-assistant sessions, and again after the
  role grants are changed many ways. Every answer is the same. The
  two-company separation and permission suites pass.
- A new check fails the build if any rule calls a helper per row or
  calls a helper without working it out once, or if any table gets a
  second read rule.

Can it be undone?
Yes: one migration restores the old rules; no data changes.

Recommendation
Approve.
```
