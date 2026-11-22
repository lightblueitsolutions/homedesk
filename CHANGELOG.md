# Change log

## P1-M2 Settings (in progress)

Added

- Settings screens: workspaces (with the Pending leads and Verification switches), stages (any number between New and Completed), custom fields, Quick Entry buttons, transport options, vehicles, external drivers and message templates. No tick-boxes, no sideways scroll at any checked width. Waiting for Tier C approval (TC-P1M2-11 to 13); shows sample data on previews until sign-in connects the database.
- Database: default stages and messages for new workspaces, default transport options for new companies, 47 more database tests.

## P1-M1 Foundation (in progress)

Added

- Project set up: app shell with left menu, top bar, live 12-hour clock on desktop, refresh button and "new update available" banner.
- Toggle switch, toggle list and per-row table toggle. No tick-boxes exist anywhere, and a test fails the build if one appears.
- Automatic checks on every change: types, lint, tests, tick-box ban, sideways-scroll test at phone and desktop widths, accessibility.
- Core records for every company (settings, branches, workspaces, roles, staff, activity log, notifications), with each company's data kept apart by the database itself. Every company has a 10-digit organisation ID. Waiting for Tier C approval (TC-P1M1-01 to 05).
- Database checks on every change: 819 tests of structure, company separation, permissions, rules and security review fixes.
