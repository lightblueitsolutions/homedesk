# P22-M4 Tier C review card: extra locks behind the screens

Decision: DL-5255. Migration: 20261230001000_internal_tables_row_rules.sql (a setting on six tables, no row changes).
Tests: 99_internal_tables_row_rules.test.sql; the browser suite runs with the new headers.

```
TC-P22M4-15  ·  Row rules on six internal tables, scripts from HomeDesk only
Area: Database settings and page headers

What changes
Six tables that only the product's own functions use get their row rules
switched on. Nobody signed in has a right on them today, and nobody gets
or loses one. The browser is told to load script files from HomeDesk's
own address only. Small scripts written inside a page stay allowed,
because Next.js needs them; so this stops a script file from elsewhere,
not a script put into the page itself.

What could go wrong
- One of the product's own functions can no longer read its table.
- A page stops working because one of its scripts is refused.
How we guard against it
- The functions own the tables, so the rules do not hold them back; the
  whole database suite passes with the rules on.
- The whole browser suite runs with the new headers. The accessibility
  test opens every page on its list at two widths and fails when the
  browser refuses a script there.
- A new internal table without row rules fails a test from now on.
```
