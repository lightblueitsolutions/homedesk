# Tier C review pack: the server key opens no table (TC-P22M4-39)

The rule is standard 8.1 §1.1 and §6.7. Decisions DL-5945 and DL-5946. Ibrahim chose "Keep it, lock it tighter" on 27 Dec 2026. The rule is not met in full: the server goes on using its key while people work, for HomeDesk's own database functions only. That is his exception, written down in docs/pre-pilot-checklist.md.

## What changes for the people who use HomeDesk

Nothing on any screen.

## What changes underneath

- The key that HomeDesk's own server uses could still read most tables and write some of them directly. The app wrote nothing that way. It read one public list (the countries, on the page that makes a new company), and the account script read the staff table. Both now go another way. The rights are taken away, and new tables no longer hand them out.
- The server still runs the same database functions. Those that act for a person check that person's session.

## What could go wrong

- Something that nobody knew of still opened a table with the key: it would stop with "permission denied". The proof below looks for that.
- If the old version of the app runs on the new database, for a minute at a release or after going back to it, the page that makes a new company says that the country is missing. Nothing is saved wrong. Try again after the release.
- No row of data changes, and nobody's own rights change.

## Proof

- The whole database test run on a copy without these rights. A few test files looked something up for themselves as the server; they now do it as the test runner. Three files test a guard behind these rights; they get the right back inside the test, so the guard still has to answer. What they test is the same.
- `supabase/tests/database/99_m13_server_key_tables.test.sql`: 10 tests over every table, column and counter in every schema, and over a table made later.
- `tests/unit/server-key.test.ts` reads the source of the app and the scripts. It is an early warning; the database is the wall.
- The nightly backup was run on the same copy and read every table (it uses its own database address).

## Way back

A new migration that gives back the one right that is missing, on the one table that needs it. The earlier rights are not needed as a whole. No data has to be changed back.
