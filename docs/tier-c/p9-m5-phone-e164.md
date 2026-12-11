# P9-M5 Tier C review cards: phone numbers stored with country code (standard v4.1 step 5)

Cards for standard v4.1 step 5 (section 12.4). "P9" marks standard v4.1 work, not a phase (DL-2505).
Decisions: DL-2640 to DL-2648. Migration: 20261211100000_std_phone_e164.sql.
Tests: 51 database tests in 99_std_phone_e164; about 30 older database test files updated to the new
form; unit tests for the phone helpers and the phone box (src/core/phone); screen tests updated.
Hosted sandbox dry run (11 Dec 2026, read-only): 13 stored numbers, 0 would fail conversion.

```
TC-P9M5-01  ·  Every saved phone number is converted to +country form
Phase list item: Standard v4.1 step 5 (section 12.4)
Area: Database (data change)

What changes
Every phone number already saved (staff, branches, customers, leads,
outside drivers, promoters, booking requests, the WhatsApp API number, the
SMS log and sign-in codes) is rewritten from "9847012345" to
"+919847012345", using each company's own phone country code. A leading 0
is dropped, a number already starting with + or 00 is kept as it is.

What could go wrong
- A number is lost, blanked or given the wrong country code.
- The change fills the activity log or sends notifications.
- The change half-runs and leaves a mix of old and new numbers.
How we guard against it
- Nothing is ever deleted. After converting, a report lists any number
  that still does not fit; if there is even one, the whole change stops
  and nothing is saved.
- Each table's own triggers are switched off by name while it runs and
  switched back on after; a test checks the activity log and
  notifications did not grow and that no trigger is left off.
- It runs as one step and can run twice with no further change (tested).
- Read-only dry run on the sandbox: 13 numbers, 0 failures.

Tested
99_std_phone_e164 (conversion, report, triggers, second run), 00_catalogue.

Can it be undone?
Yes. The national number is still the part after the country code; a
follow-up change could strip it again. No information is lost.

Recommendation
Approve.

Try it
Open any customer, staff member or branch: the number now shows with
its country code.
```

```
TC-P9M5-02  ·  The database only accepts numbers in +country form
Phase list item: Standard v4.1 step 5 (section 12.4)
Area: Database (schema), tenant separation

What changes
Twelve phone columns get a rule that refuses anything except "+" and 7
to 15 digits. The old 10-digit rules are removed. A safety net turns a
number typed without a code into +country form with the company's code
before the rule checks it, so older screens, imports and seed data keep
working. An Indian mobile must still be 10 digits starting 6 to 9.

What could go wrong
- A save that used to work is now refused.
- The safety net uses another company's country code.
- A foreign customer's number is refused.
How we guard against it
- Every save path was updated and the full database suite passes.
- The safety net uses the row's own company only, and refuses to read
  another company's settings for a signed-in user (separation test with
  a second company on +971).
- Foreign numbers are accepted when typed with their country.

Tested
99_std_phone_e164 (rule on all 12 columns, safety net, separation),
70_customers, 94_leads, 90_admin_screens, 99_booking, 99_p4_onboarding.

Can it be undone?
Yes. The rules can be dropped in a later change.

Recommendation
Approve.

Try it
Add a staff member with a short or wrong number: it is refused with a
clear message.
```

```
TC-P9M5-03  ·  SMS, WhatsApp, calls and search use the new numbers
Phase list item: Standard v4.1 step 5 (section 12.4)
Area: Messaging, customer search, onboarding

What changes
WhatsApp links and call links use the saved number directly. SMS still
goes only to Indian mobiles, as before; a foreign customer number is
saved but gets no SMS. Customer search by part of a number and by the
6-digit PIN works as before. The onboarding owner mobile uses the new
company's own code. The public booking page also receives the company's
country code (not personal data) to show in its phone box.

What could go wrong
- WhatsApp or SMS goes to a wrong number (for example "9191...").
- Search stops finding customers by part of their number.
- The booking page shows personal data.
How we guard against it
- Tests check the WhatsApp number and the SMS number for a converted
  customer; the Pay Later reminder test runs on converted data.
- Tests search by part of a number and by PIN.
- The booking page "no personal data" test lists every key it returns.

Tested
99_std_phone_e164, 85_messaging, 94_pay_later, 97_sms, 99_sms_options, 70_customers,
99_booking, 99_p4_onboarding.

Can it be undone?
Yes. These are function changes that a later change can revert.

Recommendation
Approve.

Try it
Open a job and press WhatsApp: the chat opens with the right number.
Search a customer by the last 5 digits of their mobile.
```

```
TC-P9M5-04  ·  One phone box on every phone field
Phase list item: Standard v4.1 step 5 (section 12.4)
Area: Screens (staff, customers, leads, booking, onboarding)

What changes
Every phone field becomes the same box: a locked grey country code on the
left (the company's, or the saved number's own), the number typed on the
right, and a small "Change country" button with a searchable country
list. Pasting a number that starts with + or 00 picks the country by
itself. Used on staff, branch, company support, customer, lead, first
entry, quick entry, job sheet, referral, promoter, outside driver,
booking page, location link and onboarding forms.

What could go wrong
- Staff cannot type a number from another country.
- The box breaks on a small phone or adds sideways scrolling.
- A tick-box sneaks in.
How we guard against it
- "Change country" covers every country; tests type a UK number.
- The box shrinks to 320 px; the width checks run on every pull request.
- The no-tick-box check passes.

Tested
src/core/phone tests, customers, leads, booking, referrals and settings
screen tests, no-tick-box check.

Can it be undone?
Yes. It is a screen change.

Recommendation
Approve.

Try it
Add a customer: the box shows +91 locked; press "Change country", search
"United", pick the UK and type a UK mobile.
```
