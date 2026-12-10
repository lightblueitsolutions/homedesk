# P9-M11 Tier C review cards: stronger customer link codes (standard v4.1 step 11)

Cards for standard v4.1 step 11 (section 1.6). "P9" marks standard v4.1 work, not a phase (DL-2505).
Decisions: DL-2500 to DL-2506. Migration: 20261211040000_std_link_tokens.sql.
Tests: 35 database tests in 99_std_link_tokens; updated 80_field, 85_messaging, 87_messaging_review_fixes,
99_sms_options, 99_booking, 99_p4_booking_states and the booking race check; screen tests for the booking settings.

```
TC-P9M11-01  ·  Tracking and rating links use 32-byte codes
Phase list item: Standard v4.1 step 11 (section 1.6)
Area: Public links

What changes
New tracking links (/t/) and rating links (/r/) are made from 32 random
bytes, a 43-character code, instead of 24 bytes (32 characters). As before,
only a scrambled copy (SHA-256) of the code is stored. Links already sent
keep working until they expire: 12 hours for tracking, 7 days for rating.

What could go wrong
- Links already sent stop working.
- A longer code breaks a page, an SMS or a WhatsApp message.
- A paused company's link opens.
How we guard against it
- The pages look a code up by its scrambled copy, whatever its length.
  A test makes an old 32-character link and opens it.
- The pages and routes already accepted codes up to 64 characters. The
  SMS link limit is 200 characters; a link is about 70.
- Tests check a paused company's tracking and rating links answer
  "not found", with both new and old codes.

Tested
99_std_link_tokens, 80_field, 85_messaging, 99_sms_options.

Can it be undone?
Yes. Going back would only make new codes shorter again.

Recommendation
Approve.

Try it
Dispatch an order and send the tracking link; complete it and send the
rating link. Both links are longer and open as before.
```

```
TC-P9M11-02  ·  The booking link is stored only as a scrambled copy
Phase list item: Standard v4.1 step 11 (section 1.6)
Area: Database, public links

What changes
The booking link code is no longer kept readable. HomeDesk keeps only a
scrambled copy (SHA-256). Staff see the link once: when a branch's link is
first saved, or when they press "Make a new link". The page tells them to
copy it then. Afterwards the settings page shows only when the link was
made. Lost the link? "Make a new link": the old one stops at once and its
customer sessions end. Links already shared keep working.

What could go wrong
- Links already shared, printed or posted stop working.
- Staff cannot find the link again and make a new one, so a printed link
  stops working.
- The code leaks through the activity log or a staff read.
How we guard against it
- The change stores the scrambled copy of every existing code before
  removing the readable one. Checked by running the change on a database
  with a link made the old way: it still opened, with no activity-log row.
  After it lands on the sandbox we check every link has a scrambled copy.
- "Make a new link" asks a second time and says the current link stops
  everywhere it was shared, printed or posted.
- The activity log shows the scrambled copy as [hidden]; signed-in staff
  cannot read the column at all; the settings read has no code. Tests
  check all three, and that company B cannot make a code for company A.

Tested
99_std_link_tokens (35), 99_booking (109), 99_p4_booking_states (11), the
booking race check, booking screen tests.

Can it be undone?
Partly. The readable codes are removed for good. Links keep working
either way; only showing an old code again cannot come back.

Recommendation
Approve.

Try it
Settings, Booking link and appointments: the branch shows "made on", no
link. Press "Make a new link", copy it, open it in a private window.
```
