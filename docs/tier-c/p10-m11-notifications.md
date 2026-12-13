# P10-M11 Tier C review cards: notifications and message templates (standard 6.1 section 11)

Cards for standard 6.1 section 11 (thread E). "P10" marks standard 6.1 work; "M11" is the section.
Built on the section 10 pull request (it carries PR 155's notification channels).
Decisions: DL-3520 to DL-3528.
Migration: 20261212500100_std_notification_events.sql.
Tests: 37 database tests in 99_std_notifications; 9 catalogue tests (src/core/notifications) and
7 alert tests (src/modules/messaging/alerts.test.ts); separation and catalogue checks for the three
new tables.

```
TC-P10M11-01  ·  One list of every alert, and push and email switched per alert
Standard: 6.1 sections 11.1, 11.3
Area: Database, notifications

What changes
Every alert HomeDesk sends is listed once, in code. For each staff alert the
company can switch browser push and email on or off; the bell always shows
it. Today's behaviour is the default: push stays on for exactly the alerts
that pushed before, email is off for all.

What could go wrong
- An alert stops reaching people.
- A switched-off alert still pushes, or old alerts push at once.
- One company's switch changes another company.
How we guard against it
- The bell cannot be switched off (tested). Defaults equal the old push list
  (tested in the database and in code).
- A switched-off alert is marked handled when written; the day's older
  bell-only alerts are marked once (tested).
- Switches are per company (tested; two-company separation checks).

Tested
99_std_notifications sections 1-2; catalogue tests.

Can it be undone?
Yes. Removing the switches returns every alert to its default.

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
TC-P10M11-03  ·  A company switch for email, and alert emails sent after the save
Standard: 6.1 sections 11.1, 11.2
Area: Database, notifications, email

What changes
Beside the browser push switch, the Owner gets an email switch for the whole
company. When an alert's email is on, the email waits in an outbox and is
sent after the save. Nothing is sent until the email service is set up.

What could go wrong
- An email problem stops a save.
- Emails pile up and all go out later.
- An email goes twice.
How we guard against it
- The save never waits on email; email and push run side by side and one
  failing never stops the other (tested).
- Switching email off closes what is waiting; nothing older than a day is
  sent (tested).
- Each email is taken once (tested).

Tested
99_std_notifications section 2; alert tests.

Can it be undone?
Yes. Switching email off stops all alert emails at once.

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
