# P1-M5 Tier C review cards: messaging and notifications

Draft cards from the messaging thread (Phase 1 build step 10), for the lead's P1-M5 review pack. Pull request: draft, built on main after jobs (#9, #17). Not merged.
Decisions: DL-130 to DL-137. Tests: 135 new database tests (files 85 to 87) plus the two-company separation and catalogue gates over the four new tables, and 32 new unit and screen tests; all database tests and all 212 unit tests pass locally. The rating page was checked for sideways scrolling at 320, 360, 375, 390, 412, 430, 768, 1280 and 1920 pixels; the staff screens are in the CI width gate.

```
TC-P1M5-01  ·  Messaging tables and who can see them
Phase list item: Phase 1, items 1 and 2 (schema, separation)
Area: Database, row level security

What changes
Four new tables: the message log (what was opened on a job, by whom,
when), rating links, ratings, and the named people who may see ratings.
Every row carries the company. Nobody can write to these tables directly:
every change goes through a checked database action that only the HomeDesk
server can call. The message log and ratings can never be changed or
deleted. A rating link keeps only a scrambled copy (hash) of its code, and
no signed-in person can read even that.

What could go wrong
- One company sees another company's messages or ratings.
- Someone edits or deletes a bad rating.
- A stolen database copy lets someone use rating links.
How we guard against it
- Row level security on every table, tested with two companies for every
  built-in role (read, insert, update, move, delete).
- Log and ratings refuse every change and delete, even from the server.
- Only a hash of each link code is stored; the code itself is sent once,
  inside the WhatsApp message.

Tested
Separation and catalogue gates over all four tables; 87 messaging tests.

Can it be undone?
Yes, before real data exists. Afterwards tables are only added to.

Recommendation
Approve.
```

```
TC-P1M5-02  ·  Customer messages (wa.me) and who may send them
Phase list item: Phase 1, items 1 and 5 (permissions); section 11.1
Area: Permissions, customer contact details

What changes
A job shows a button for each of its workspace's switched-on messages.
The message is filled in from the job (name, job number, branch, date,
and so on) and shown first; "Open WhatsApp" then opens WhatsApp on the
person's own phone or WhatsApp Web with the customer's number and the
text. HomeDesk records "Message opened: template, by, time". It cannot
know if the message was actually sent. The message text is not stored.
Who may do it (DL-132): the Owner; desk staff of the branch who see
customers in full; and people on the job itself, only when the company
shares customer numbers with field staff.

What could go wrong
- Field staff get a customer's number when the company hides numbers
  from them (the WhatsApp link contains the number).
- A message goes to the wrong customer or carries another job's details.
- A link inside a message points somewhere other than HomeDesk.
How we guard against it
- With "Share customer contact with field staff" off, field staff cannot
  open any message (tested).
- The database fills every placeholder from the job itself; another
  workspace's message cannot be used on the job (tested).
- The tracking link and the rating link are made by the database at the
  moment the message opens; when the customer may still be using an
  earlier link, the screen asks before replacing it (DL-137).
- Each opening is logged with the person and their verified internet
  address.

Tested
Placeholders filled correctly; blank parts listed before sending; desk,
field (sharing on and off), verifier, other company; no mobile; switched-
off message; activity log address.

Can it be undone?
Yes. A message already opened in WhatsApp is outside HomeDesk.

Recommendation
Approve.
```

```
TC-P1M5-03  ·  Rating links, the public rating page and who sees ratings
Phase list item: Phase 1, section 11.2 to 11.4; assumptions 01-8, 01-9
Area: Compliance (customer feedback), public page, permissions

What changes
After a job is Completed, staff can send a one-time rating link (valid
7 days, one submission; a newer link replaces an older unused one). The
customer's page shows only the branch's trade name, the job date and the
star rows, with "Sent with HomeDesk". A 1 or 2 star row alerts the
branch's managers (the Owner when there are none). A 5-star rating (or any
rating, if the Owner chooses) shows staff the Google review prompt with
the branch's Google review link. The low-rating alert names only the
job, not the stars (DL-137). Ratings are shown by role ("View
ratings", Branch Manager by default) or only to people the Owner names;
the Owner always sees them (DL-134).

What could go wrong
- Someone guesses or reuses a link and rates many times.
- The page shows another customer's name, number or address.
- A rating is seen by people the company did not allow.
How we guard against it
- 32-character random codes (guessing is impossible); each link works
  once and for 7 days; each server also slows repeated tries from one
  internet address.
- The page receives four facts only (state, trade name, job date, kind of
  workspace); tested that nothing else comes back.
- The database applies the visibility setting on every read; tested with
  "by role" and "named people", and across two companies.

Tested
Not before Completed; switch off; used twice; expired; replaced; bad
code; stars 1 to 5; low-rating alert; Google prompt 5-star yes, 4-star no,
"Any rating" yes; visibility both ways.

Can it be undone?
Yes. Ratings already received are kept (they never change).

Recommendation
Approve.
```

```
TC-P1M5-04  ·  Bell, pending-lead alert and web push
Phase list item: Phase 1, section 11.4; Ibrahim's requirement 5
Area: Notifications, devices, privacy

What changes
A bell in the top bar with the unread count and the last 50
notifications; tapping one opens the record. A new pending lead shows a
large alert across the top of every screen (the workspace home keeps its
own). The alert and the notices go away for everyone once the lead is
confirmed or cancelled. "Job dispatched to you" tells the job's people
when it goes out (DL-137). Each person can switch on push per device in My profile; the push
itself carries no content: the device wakes and asks HomeDesk, signed in,
what to show. Nothing is sent until the company's push keys are added in
Vercel (free; steps in docs/push-setup.md).

What could go wrong
- A shared phone or computer shows one person's alerts to another, or
  across companies.
- Customer details travel through Google's or Apple's push services.
- Push is silently not working.
How we guard against it
- A browser belongs to the last person who switched push on; the database
  moves it and tests check no cross-company push.
- Pushes carry no content at all.
- My profile says plainly when push is not set up, blocked or unsupported,
  and gives the iPhone "Add to Home Screen" hint.

Tested
Each notification pushed once; bell-only events not pushed; one company's
run never includes another's; device switched off when the push service
says it is gone; signed token checked against the public key.

Can it be undone?
Yes. Push can be switched off for everyone with one Vercel setting.

Recommendation
Approve.
```

```
TC-P1M5-05  ·  Repeated reminders while a pending lead waits
Phase list item: Phase 1, section 11.4; Ibrahim's requirement 5
Area: Notifications, workspace settings, database schedule

What changes
Each workspace gets a "Lead reminders" switch (on by default) and an
interval (10 minutes by default; 2 to 120) next to its Pending leads
switch. While a lead stays pending, everyone who handles that branch's
job queue is reminded again at that interval: on the bell, as the large
alert on every screen, and as a push. A database schedule checks every
minute. Reminders stop when the lead is confirmed or cancelled.

What could go wrong
- The bell fills up with reminders for the same lead.
- Reminders go to people of another branch or company.
- Reminders continue after the lead is confirmed.
- Phones buzz all night for a lead entered late.
How we guard against it
- A new reminder marks that person's earlier notices for the lead as
  read: one unread notice per waiting lead (tested).
- Only the branch's job queue watchers of the same company (tested).
- Only leads still pending and not cancelled (tested).
- Night reminders run until the nightly auto-cancel; an Owner can
  lengthen the interval or switch reminders off per workspace. A
  quiet-hours setting is an open question for Ibrahim (DL-136).

Tested
23 database tests (file 86): defaults, limits, Owner may change and
field staff may not, timing at 9, 10 and 20 minutes, repeat runs change
nothing, switch off, confirmed lead, recipients, push, schedule; a
settings screen test.

Can it be undone?
Yes: switch reminders off per workspace, or remove the schedule.

Recommendation
Approve.
```

```
TC-P1M5-06  ·  Pending lead sound per workspace
What it does
Adds three workspace settings: sound on/off, which of 12 built-in
sounds, and its volume. The repeat uses the reminder setting
(TC-P1M5-05), now allowed from 1 minute. A new Settings screen sets
them; the bell rings the sound for new pending leads and reminders on
devices where sound is switched on. The reminder function (server-only)
now allows 20 seconds of grace, so every 1 minute rings every minute.

What could go wrong
- Another company, or field staff, changes a workspace's sound.
- A bad value saved (unknown sound, silent or deafening volume).
- Every old notice rings at once when a page opens.
- Reminders every minute flood the bell.
How we guard against it
- The same row rules as all workspace settings: only people who manage
  settings in the same company (tested).
- Database checks: only the 12 sound names, volume 10 to 100, repeat
  1 to 120 minutes (tested).
- Only notices that arrive after the page opened ring, at most one per
  check (tested).
- A new reminder marks the earlier one for the lead as read
  (TC-P1M5-05), so one unread notice per lead.

Tested
16 database tests (file 88, incl. a run 59.9 s after the last); 8 sound tests; 9 screen tests (bell,
device offer, settings screen); the reminder test now refuses 0.

Can it be undone?
Yes: switch the sound off per workspace or on the device; the columns
can be dropped without touching any record.

Recommendation
Approve.
```
