# Tier C review cards: Sign-in limits (SaaS standard 6.1, section 1.4)

Cards from P61-M11 (standard 6.1 step 2, thread A). Ibrahim's audit answer 6 (12 Dec 2026): a lock from wrong passwords opens by itself after 15 minutes. Decisions: DL-3100 to DL-3102. Migration: 20261212100000_std61_sign_in_limits.sql. Tests: 16 new database tests (99_std61_sign_in_limits) and test 40 of 99_std_sign_in updated to the new code rule.

```
TC-P61M11-01  ·  A lock opens by itself after 15 minutes
Phase list item: Standard 6.1 section 1.4, Tier C (login)
Area: app_auth.sign_in_state, sign-in, Unblock

What changes
After 5 wrong passwords or codes, the account is locked for 15
minutes and then opens by itself. A manager can still Unblock it
sooner. Super admins work the same way. The activity log shows
"unlocked by itself after 15 minutes".

What could go wrong
- Someone guessing passwords gets 5 more tries every 15 minutes.
How we guard against it
- 20 failures from one internet address in 15 minutes still block
  that address. Locks and openings are logged. Tested.

Can it be undone?
Yes: a later change can go back to manager-only unlock.

Recommendation
Approve (your answer 6).
```

```
TC-P61M11-02  ·  Five wrong tries within 10 minutes
Phase list item: Standard 6.1 section 1.4, Tier C (login)
Area: app.auth_count_failure

What changes
Only wrong tries in the last 10 minutes count towards the lock.
A wrong password last week no longer counts against you today.

What could go wrong
- A slow guesser (one try every few minutes) is never locked.
How we guard against it
- The internet-address block still applies, and the standard
  sets this window. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P61M11-03  ·  Three sign-in codes per person in 5 minutes, all kinds together
Phase list item: Standard 6.1 section 1.4, Tier C (login)
Area: app.auth_code_quota_ok

What changes
At most 3 email codes per person in any 5 minutes, counting
codes after a password, email-code sign-ins and Owner handover
codes together (before, each kind had its own 3).

What could go wrong
- Someone who knows a person's username asks for 3 codes and
  that person waits up to 5 minutes for their next code.
How we guard against it
- One internet address may ask for at most 10 codes in 5
  minutes; nothing is sent to the stranger; the wait is short.
  This is what the standard asks for. Tested.

Can it be undone?
Yes: a later change can count each kind separately again.

Recommendation
Approve.
```
