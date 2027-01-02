# P12-M1 Tier C review cards: Android driver app location

Cards for the Android driver app (Ibrahim, 13 Dec 2026). "P12" marks this piece of work, not a phase.
Decisions: DL-4200 to DL-4211. Migration: 20261213900000_driver_app_location.sql.
Tests: 53 database tests in 99_driver_app; catalogue (1,267) and separation (3,958) gates include the new
table; 5 unit tests in src/modules/driver-app/model.test.ts. Not tested on a real Android phone yet.

```
TC-P12M1-01  ·  New table: the driver's location trail
Area: Schema / Tenant separation / Compliance

What changes
One new table keeps the points the Android app records every 30 seconds
during a job: driver, job, time, latitude, longitude and accuracy. Each
row belongs to one company. A driver can only add points for themselves,
for the job they are doing, and only through HomeDesk's server. Only the
same company can read them: the driver, the branch managers of the job's
branch and the Owner (and HomeDesk's super admin, as already accepted).

What could go wrong
- Another company sees a driver's route.
- A driver (or anyone) adds fake points, or changes or deletes points.
- A colleague who is not a manager sees another driver's route.
How we guard against it
- Row level security on, checked by the two-company separation gate: the
  other company reads, adds, changes and deletes nothing.
- No one has the right to write to the table directly; a test proves a
  driver's own direct insert is refused. Points never change; a delete by
  a signed-in person is refused by the database.
- Tests: the driver and the Owner read the trail, another driver reads 0.

Tested
99_driver_app (69), 00_catalogue, 10_separation: all pass.

Can it be undone?
Yes, with effort: the table can be emptied and removed by a new migration.

Recommendation
Approve.
```

```
TC-P12M1-02  ·  The phone's upload pass and sign-out
Area: Login and permissions / Compliance

What changes
When a driver's job is in progress, the app asks HomeDesk for an upload
pass for that job. HomeDesk gives it only to the job's tracked person
and logs "tracking started" (never where). The phone's tracker uses the
pass to send points even when the app is closed. Every upload is checked
again: the pass's signature, its age (at most 14 hours), that the
driver has not signed out, is not disabled, locked or suspended, and the
job. Pressing Sign out stops tracking and deletes points not yet sent.

What could go wrong
- A stolen or copied pass lets someone send points.
- Tracking continues after the driver signs out.
- Points are put on another company's or another driver's job.
How we guard against it
- The pass is signed with a private key inside the database and is never
  stored. It works only for one driver, one job, while the job lasts, and
  stops at sign-out. Tests: a changed pass, a made-up pass, a pass for
  another company and a 15-hour-old pass are all refused.
- Tests: Sign out stops it; a locked person stops; going idle with the
  phone in a pocket does not (DL-4205). Once the phone has gone idle, Sign
  out everywhere, "End my other sessions", a password change and a password
  reset by emailed link still stop
  it, tested through the real buttons' server steps (DL-4212, found in the
  independent review). Signing out of a different device does not.
- Points recorded before the job started, after it ended, in the future or
  off the globe are skipped.

Tested
99_driver_app (69): all pass. Not tried on a real phone yet.

Can it be undone?
Yes: removing the two server doors stops all uploads at once.

Recommendation
Approve.
```

```
TC-P12M1-03  ·  When the full trail is kept
Area: Compliance

What changes
While a job is in progress the job's live position always moves (the
dispatch map and the customer's tracking link, as today). The full
30-second trail is kept only when the Owner switched on 30-day location
history and the driver agreed in their profile, the rule HomeDesk already
follows. Your decision card on this question decides it (DL-4203).

What could go wrong
- A route is kept without the company's or the driver's agreement.
- A point sent twice on a weak signal is saved twice.
How we guard against it
- Tests: with history off nothing is kept; with history on and consent,
  points are kept; the same points sent again are saved once.

Tested
99_driver_app (69): all pass.

Can it be undone?
Yes, easily: one database rule decides it.

Recommendation
Approve (with the answer you choose on the decision card).
```

```
TC-P12M1-04  ·  Deleting location trail
Area: Destructive / Compliance

What changes
Trail points are deleted automatically: after 30 days (or the company's
shorter limit) by the nightly clean-up and a daily safety-net run, and at
once when the driver withdraws consent or the company switches history
off. Nothing else can delete them.

What could go wrong
- Points are deleted too early, or never.
- Switching one company's history off deletes another company's trail.
How we guard against it
- Tests: points older than 30 days go, newer stay; withdrawing consent
  deletes only that driver's trail; switching off deletes only that
  company's trail.

Tested
99_driver_app (69): all pass.

Can it be undone?
No: deleted points are gone, by design (the 30-day rule).

Recommendation
Approve.
```
