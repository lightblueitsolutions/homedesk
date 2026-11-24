# Tier C review cards: SMS options (Phase 3 step 14)

Phase 3 step 14 (P3-M4; Phase 3 section 14; Tier C list item 10: customer code for cancel and mobile change). Decisions: DL-1550 to DL-1561. Migration: 20261202100000_p3_sms_options.sql. Tests: 76 database tests (99_sms_options), two new two-connection race checks (16: two cancels with one code; 17: one rating SMS sent twice), 11 unit and screen tests, and the existing SMS, jobs, customers, messaging and field tests.

```
TC-P3M14-01  ·  Cancel with the customer's code
Phase list item: Phase 3 Tier C list item 10 (customer code for cancel)
Area: Cancellation control (company setting), job cancel rules

What changes
Cancellation control gets a third choice, "Needs customer code".
Staff send the customer a 6-digit code by SMS from the cancel window,
type what the customer reads out, and the order is cancelled at once.
Without a code the cancellation waits for a manager, exactly as
"Needs approval". Managers who approve cancellations cancel at once as
today. Pending leads need no code.

What could go wrong
- An order is cancelled without the customer agreeing.
- One code cancels a different order, or is used twice.
- Wrong guesses are not counted, so a code can be guessed.
- An order can never be cancelled because the customer cannot be
  reached or SMS credits are finished.
How we guard against it
- The code is made for that job and its customer only; the server
  checks it in its own step (each wrong try is saved, 5 tries, 10
  minutes), then the database uses it once. Tested, and a race test
  shows two cancels with one code: the second waits, then is refused.
- Without a code the cancel becomes a request for a manager, so
  nothing gets stuck. Tested.
- Each code use is written in the activity log.
- Only people who may cancel the job can send a code; another company
  cannot. Tested.

Can it be undone?
A cancellation is not undone (as today). The setting can be switched
back any time.

Recommendation
Approve.
```

```
TC-P3M14-02  ·  Code to the new number when a mobile changes
Phase list item: Phase 3 Tier C list item 10 (customer code for mobile change)
Area: Customers, change of mobile

What changes
While the company's switch is on (default on) and SMS can be sent,
changing a customer's mobile sends a code to the NEW number; the change
is saved only with that code. When SMS cannot be sent (no credits, no
registered text, gateway not set up) the change works as before.

What could go wrong
- A wrong or mistyped number is saved, and the customer's codes and
  links go to a stranger.
- The code is skipped by calling the old change directly.
- A code sent to one number confirms a different number.
How we guard against it
- The old direct change is refused while a code is needed. Tested.
- The code is for that customer and that exact new number. Tested.
- A number that already belongs to another customer is refused before
  any code is sent (the screen offers Merge, as before). Tested.
- Same permission, reason and masked-number activity log as before.
- The code is skipped only when the SMS gateway itself is not set up
  (or the new number cannot get an SMS at all); a failed check never
  skips it, and every change without a code is logged with why
  (DL-1560, DL-1561, from the independent review). Tested.

Can it be undone?
Yes: the mobile can be changed again (with a new code).

Recommendation
Approve.
```

```
TC-P3M14-03  ·  Rating link and tracking link by SMS
Phase list item: Phase 3 Tier C list item 2 (SMS credits) and 10
Area: Messaging, dispatch, SMS credits, registered texts

What changes
Two company switches (default off). When on, "Send by SMS" sits beside
"Send rating link" and "Send tracking link". The SMS carries the link
in DLT's link place ({#url#}); the stored copy hides it. Each SMS uses
credits; the send is listed in the job's Messages log.

What could go wrong
- Credits are taken twice for one tap, or go below zero.
- A double tap replaces the link just texted, so it stops working.
- A link points at a site that is not HomeDesk.
- Someone sends a link they could not send by WhatsApp.
How we guard against it
- Credits come only from the credit ledger, refused below zero (PR
  57). One tap = one request key: a repeat answers "already sent"
  before any new link is made. A race test shows two at once: one SMS,
  one live link, one credit. Same kind again within 2 minutes is
  refused.
- Links start only with the server's configured https address, never
  a visitor's; until set, no link SMS is offered.
- The same people and rules as the WhatsApp buttons. Tested.

Can it be undone?
Credits for an SMS the gateway refuses come back. A sent SMS cannot be
called back; the link can be replaced by sending again.

Recommendation
Approve. Light Blue must register the two link texts on DLT with
{#url#} and whitelist the domain (docs/sms-setup.md).
```

```
TC-P3M14-04  ·  SMS option switches and what staff may read
Phase list item: Phase 3 Tier C list item 10
Area: Settings, permissions, separation

What changes
Settings, "SMS credits and options": three switches, Owner only. Staff
screens read only the switches (public.sms_options), never credits or
numbers. One server-only door for all SMS option actions.

What could go wrong
- A non-Owner changes the switches.
- Another company's switches or credits are read.
- The door is called directly from a browser.
How we guard against it
- Owner only, checked in the database; changes logged. Tested.
- Each company reads only its own; the SMS row stays Owner only.
  Tested with two companies.
- The door and the inner rules are server key only. Tested.

Can it be undone?
Yes: switch back.

Recommendation
Approve.
```
