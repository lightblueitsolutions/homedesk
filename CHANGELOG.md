# Change log

## P1-M2 Customers (in progress)

Added

- Customer records for every company: customers, addresses, notes, flags, photos, and India pin code centres for map positions. One customer per mobile number per company; numbers are cleaned the same way everywhere. Waiting for Tier C approval (TC-P1M2-01 to 06).
- Screens: customer directory with search and filters, customer page (profile, addresses, notes, photos), quick create with live mobile lookup, flag list, CSV import with a dry run, and a global search page.
- Merge, change mobile and remove personal details, each with a reason, a permission and a log entry. Personal details never enter the activity log.
- Database checks: 92 new customer tests, including two-company separation of every table and of stored files.

## P1-M1 Foundation (in progress)

Added

- Project set up: app shell with left menu, top bar, live 12-hour clock on desktop, refresh button and "new update available" banner.
- Toggle switch, toggle list and per-row table toggle. No tick-boxes exist anywhere, and a test fails the build if one appears.
- Automatic checks on every change: types, lint, tests, tick-box ban, sideways-scroll test at phone and desktop widths, accessibility.
- Core records for every company (settings, branches, workspaces, roles, staff, activity log, notifications), with each company's data kept apart by the database itself. Every company has a 10-digit organisation ID. Waiting for Tier C approval (TC-P1M1-01 to 05).
- Database checks on every change: 819 tests of structure, company separation, permissions, rules and security review fixes.
