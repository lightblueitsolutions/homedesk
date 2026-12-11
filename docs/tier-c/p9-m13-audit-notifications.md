# P9-M13 Tier C review cards: audit trail and notifications (standard v4.1 steps 13 and 14)

Cards for standard v4.1 step 13 (sections 10.2, 10.3) and step 14 (section 11). "P9" marks standard
v4.1 work, not a phase (DL-2505).
Decisions: DL-2920 to DL-2928, DL-2940 to DL-2942.
Migrations: 20261211600000_std_audit_trail.sql, 20261211600100_std_notification_channels.sql.
Tests: 56 database tests in 99_std_audit_trail; permission fixture in 20_permissions; 11 screen-model
tests in src/modules/access/activity-model.test.ts; three new routes in the browser width,
tick-box and accessibility gates.

```
TC-P9M13-01  ·  Each activity entry keeps the person's name and device
Phase list item: Standard v4.1 step 13 (section 10.2)
Area: Database, activity log

What changes
Every new activity log entry now keeps the name of the person who acted,
as it was at that moment, and the device they used (for example "Chrome on
Windows"). The database fills both itself from the live sign-in; whatever
the screen sends is ignored. A later rename does not change old entries.
Faster look-ups per person and per location.

What could go wrong
- Someone writes a false name or device into an entry.
- Old entries get changed to add names.
- Saving anything becomes slower.
How we guard against it
- Tests write a fake name and device; the database replaces them.
- Old entries are untouched: the log still refuses every change (tested).
  They show today's name, as before.
- One small look-up by key per entry.

Tested
99_std_audit_trail (sections 1 and 2).

Can it be undone?
Yes. The two new columns can be left empty again by removing the rule.

Recommendation
Approve.

Try it
Change a staff member's phone number, then open Activity log: the entry
shows your name and "on Chrome on ..." with the address.
```

```
TC-P9M13-02  ·  Activity log: filter by location and area; Activity tab per person
Phase list item: Standard v4.1 step 13 (section 10.3)
Area: Activity log, staff pages

What changes
The Activity log gets two more filters: location and area (Orders, Money,
Staff and sign-in...). Each staff member's page gets two tabs, Profile and
Activity. Activity shows everything the person did and everything done to
their account (their record, locations, managed locations, photo,
documents, driver profile). Same permission as the Activity log.

What could go wrong
- A branch manager sees entries of locations they do not manage.
- Someone without the log permission sees a person's trail.
- Another company's entries show.
How we guard against it
- The same row security as the Activity log decides every row; the new
  page reads through it as the signed-in person.
- Tests: no permission, an empty trail; another company, nothing; a row in
  both halves shows once; paging works.

Tested
99_std_audit_trail (section 3), 90_admin_screens.

Can it be undone?
Yes. Screen and read only; nothing is stored.

Recommendation
Approve.

Try it
Staff > open a person > Activity. Activity log > pick a location and an
area > Show.
```

```
TC-P9M13-03  ·  Download the activity log, with its own permission
Phase list item: Standard v4.1 step 13 (section 10.3)
Area: Permissions, exports

What changes
A Download button on the Activity log saves up to 10,000 entries that
match the filters, as a spreadsheet file. A new permission, "Download
activity log", is off for every built-in role; the Owner always may. A
custom role needs it plus "View activity log". Every download is itself
written to the Activity log, with the filters used and the address.

What could go wrong
- Someone without the permission downloads the log.
- The file holds entries the person may not see on screen.
- A cell in the file runs as a formula in a spreadsheet.
How we guard against it
- The database checks the permission before anything is read (tested for
  a branch manager and for a role with only the download permission).
- The rows are read through the same row security as the screen.
- Cells starting with = + - or @ get an apostrophe (tested).
- A connected AI assistant can never download.

Tested
99_std_audit_trail (section 4), 20_permissions, activity-model tests.

Can it be undone?
Yes. Remove the button and the permission; files already saved stay with
whoever saved them.

Recommendation
Approve.

Try it
As the Owner: Activity log > Download. Then filter by "Staff and sign-in":
the download itself is listed.
```

```
TC-P9M13-04  ·  My profile shows my own sign-ins
Phase list item: Standard v4.1 step 13 (section 10.3)
Area: Sign-in data

What changes
My profile lists my last 20 sign-ins: when, device, internet address, last
active, and whether it is this device, still signed in, or how it ended.
Nobody sees anyone else's sign-ins here.

What could go wrong
- A person sees another person's sign-ins.
- A signed-out page reads sign-ins.
How we guard against it
- The database answers only for the live session's own person (tested
  with two people and with no session).

Tested
99_std_audit_trail (section 5).

Can it be undone?
Yes. Read only.

Recommendation
Approve.

Try it
My profile > My sign-ins: the top row says "This device".
```

```
TC-P9M13-05  ·  Company switch for browser push alerts
Phase list item: Standard v4.1 step 14 (section 11)
Area: Settings, notifications

What changes
Settings > Notification channels. In the app (the bell) is always on and
cannot be switched off. Browser push gets a company switch, on by default
(as today). Only the Owner changes it. While off, no push goes to any
device of the company, and My profile says the company switched it off.

What could go wrong
- Someone other than the Owner switches push off.
- In-app alerts stop.
- A pending lead alert is missed.
How we guard against it
- The database refuses anyone but the Owner, and refuses switching in-app
  off (tested).
- The bell keeps every alert; only the push to closed screens stops.
- Default stays on; the other company's pushes still go (tested).
- Alerts made while push was off are never pushed later in a burst
  (tested).

Tested
99_std_audit_trail (section 6), 85_messaging.

Can it be undone?
Yes. Switch it back on.

Recommendation
Approve.

Try it
As the Owner: Settings > Notification channels > Browser push off. My
profile now says the company switched push off.
```

```
TC-P9M13-06  ·  Bell notifications are removed after 90 days
Phase list item: Standard v4.1 step 14 (section 11)
Area: Destructive (scheduled removal)

What changes
Once a day (08:05 India time) HomeDesk removes bell notifications older
than 90 days, at most 200,000 a run. Nothing else is removed.

What could go wrong
- Newer notifications are removed.
- Something people need is lost.
How we guard against it
- Tests: notifications younger than 90 days stay; older ones go.
- Notifications are reminders only. What happened stays in the activity
  log and on the orders, payments and other records, which are never
  removed by this.

Tested
99_std_audit_trail (section 6).

Can it be undone?
The schedule can be stopped at once. Notifications already removed cannot
come back (they are reminders, not records).

Recommendation
Approve.

Try it
Nothing to see for 90 days. The schedule is listed as
homedesk-notification-cleanup.
```
