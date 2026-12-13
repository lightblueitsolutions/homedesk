# Tier C review cards: Sessions (SaaS standard 6.1, section 5.5)

Cards from P61-M12 (standard 6.1 step 2, thread A). Ibrahim's audit answer 12 (12 Dec 2026): automatic sign-out after 1 hour to 30 days, plus an optional daily time; default 8 hours. Decisions: DL-3110 to DL-3115. Migration: 20261212101000_std61_sessions.sql. Tests: 31 new database tests (99_std61_sessions), test 73-75 of 90_admin_screens moved from 45 to 90 minutes, unit tests for the place.

```
TC-P61M12-01  ·  Automatic sign-out: 1 hour to 30 days
Phase list item: Standard 6.1 section 5.5, Tier C (login)
Area: tenant_settings.idle_sign_out_minutes, company settings door

What changes
The Super Admin can choose 1 hour up to 30 days of inactivity
before automatic sign-out. New companies start at 8 hours.
Companies already set below 1 hour keep that until they change it.

What could go wrong
- A company picks 30 days and a shared computer stays signed in.
How we guard against it
- Every session still ends after 7 days at most, and the daily
  sign-out time (next card) can end it each evening. Tested.

Can it be undone?
Yes: the range can be narrowed again.

Recommendation
Approve (your answer 12).
```

```
TC-P61M12-02  ·  Daily sign-out time
Phase list item: Standard 6.1 section 5.5, Tier C (login)
Area: tenant_settings.daily_sign_out_time, app_auth.sessions.ends_at, live-session check

What changes
Optionally, everyone is signed out at a fixed time each day, in
the company's time zone. It applies from each person's next
sign-in. The sign-in page then says why.

What could go wrong
- Someone working late is signed out mid-task.
How we guard against it
- It is off unless the Super Admin sets it; the time is shown
  with the time zone. The person simply signs in again. Tested,
  including a sign-in after the time (ends next day).

Can it be undone?
Yes: clearing the time switches it off.

Recommendation
Approve.
```

```
TC-P61M12-03  ·  Signed-in devices for each person
Phase list item: Standard 6.1 section 5.5, Tier C (login)
Area: my_sessions, sign_in_action (end_session, end_my_others), My profile

What changes
My profile lists where you are signed in: device, approximate
place, address, when you signed in and when last active. You can
sign out any other device, or all others at once.

What could go wrong
- Someone ends another person's device.
How we guard against it
- The database checks the device is yours (or you are the Super
  Admin of the same company) before ending it. Tested, including
  across two companies.

Can it be undone?
Yes. A signed-out device just signs in again.

Recommendation
Approve.
```

```
TC-P61M12-04  ·  Super Admin sees and signs out devices
Phase list item: Standard 6.1 section 5.5, Tier C (login)
Area: access_sessions, staff page

What changes
On each person's staff page the Super Admin sees their signed-in
devices and can sign out a chosen one (before: only "sign out of
all devices" and a count). Each ending is in the activity log.

What could go wrong
- Other staff see where colleagues are signed in.
How we guard against it
- Only the Super Admin (Owner) gets the list; anyone else reads
  an empty list. Never another company's devices. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```
