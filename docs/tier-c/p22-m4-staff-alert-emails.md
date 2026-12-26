# P22-M4 Tier C review card: staff alerts by email, and the company's own words for alerts

TC-P22M4-10 is the line "Staff alerts: you choose which also go by email. All start off." It takes
the place of TC-P10M11-01 and TC-P10M11-03. Decisions: DL-3520 to DL-3528, DL-3530, DL-3531, DL-5251, DL-5252.
Migration: 20261230000800_std61_notification_events.sql.
Tests: 60 database tests in 99_std_notifications, the catalogue tests in src/core/notifications, the
alert tests in src/modules/messaging/alerts.test.ts, and separation checks for the three new tables.

```
TC-P22M4-10  ·  Choose which staff alerts also go by email
Standard: 6.1 sections 11.1 to 11.3
Area: Database, notifications, email

What changes
Every staff alert is listed in one place. For each one the company can
switch browser push and email on or off; the bell always shows it. A
company switch for email sits beside the one for push. Email starts off
for every company and every alert, so nobody gets an email on the day
this arrives. Push stays on for exactly the alerts that pushed before.
An alert email waits in a list and is sent after the save.

What could go wrong
- Emails start going out that nobody asked for.
- An alert stops reaching people, or an old one is pushed late.
- An email problem stops a save, or an email goes twice.
- One company's switch changes another company.
- Someone who left still gets emails.
How we guard against it
- Both switches start off, and one alone sends nothing (tested). The
  screen says so when the company switch is off.
- The bell cannot be switched off. The push defaults equal the old list.
  Alerts that waited from before are not pushed late (tested).
- The save never waits on email. An email is tried again only when the
  service clearly refused it for now. When it may have arrived, it is
  left, so it cannot become a second email. Five tries at most, nothing
  older than a day is sent, and every email ends with an outcome (tested).
- Switches are per company (tested, with two-company separation checks).
- Only people who can still sign in get an email, and none goes out for
  a suspended company (tested).

Tested
99_std_notifications sections 1, 2 and 3; catalogue tests; alert tests.

Can it be undone?
Yes. Switching email off stops all alert emails at once.

Recommendation
Approve.
```

```
TC-P10M11-02  ·  The company's own words for each alert
Standard: 6.1 section 11.4
Area: Database, notifications

What changes
The Owner (or anyone with the manage-settings right) can write the
company's own text for each alert, in the app and by email, using only the
names that alert offers (for example {job_number}), and reset it to the
default.

What could go wrong
- A text uses a name that has no value, and staff see blanks.
- A text shows something meant for another company.
- Someone without the right changes texts.
How we guard against it
- Unknown names cannot be saved (server and database, tested).
- Texts are read only inside their company (tested).
- Only the Owner or the manage-settings right may save (tested); each save
  and reset is in the activity log.

Tested
99_std_notifications sections 3-4; alert tests.

Can it be undone?
Yes. Reset brings back the default text; removing the feature shows the
defaults again.

Recommendation
Approve.
```

```
TC-P10M11-04  ·  The bell and push show the company's words
Standard: 6.1 sections 11.3, 11.4
Area: Notifications

What changes
The bell, the pop-up alert and the phone push show the company's own text
for an alert when it has one. A push shows the newest alert whose push is on
for the company.

What could go wrong
- A push shows a bell-only alert.
- A saved text takes long to show.
How we guard against it
- The device picks only alerts whose push is on for the company (tested).
- Texts are kept for one minute per server, so a change shows within a
  minute.

Tested
Alert tests.

Can it be undone?
Yes, without data change.

Recommendation
Approve.
```
