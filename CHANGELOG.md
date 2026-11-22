# Change log

## P1-M1 Foundation (in progress)

Added

- Project set up: app shell with left menu, top bar, live 12-hour clock on desktop, refresh button and "new update available" banner.
- Toggle switch, toggle list and per-row table toggle. No tick-boxes exist anywhere, and a test fails the build if one appears.
- Automatic checks on every change: types, lint, tests, tick-box ban, sideways-scroll test at phone and desktop widths, accessibility.
- Core records for every company (settings, branches, workspaces, roles, staff, activity log, notifications), with each company's data kept apart by the database itself. Every company has a 10-digit organisation ID. Waiting for Tier C approval (TC-P1M1-01 to 05).
- Database checks on every change: 809 tests of structure, company separation, permissions, rules and security review fixes.
