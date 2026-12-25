# Tier C review card: list of callable functions checked in CI, one error-code map (standard 6.1 §1.8, §1.9)

Decisions: DL-3640 to DL-3643. Migration: 20261212600200_std1_8_function_exposure.sql. Tests: new CI step "Function exposure matches docs/security-review.md", unit tests tests/unit/error-codes.test.ts, all 1,005 unit tests.

```
TC-P10M1-01  ·  Every function the app can call is listed and checked
Standard: 6.1 §1.8
Area: docs/security-review.md (new), scripts/check-function-exposure.mjs
      (new CI step in the database job), one revoke on the hosted
      project's own rls_auto_enable() function

What changes
A written list of the 134 database functions a signed-in browser can
call, who may call each and what guards it, and an empty list of what a
signed-out visitor may call. CI compares the database with the list on
every pull request and fails on any difference. The hosting platform's
own rls_auto_enable() can no longer be run by signed-out visitors.

What could go wrong
- A pull request that adds a function fails until the list is updated.
  That is the point of the check.
How we guard against it
- The check reads the live test database, so the list cannot drift.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P10M1-02  ·  One shared map from database refusal codes to messages
Standard: 6.1 §1.9
Area: src/core/errors/codes.ts (new); the error readers of money, driver
      pay, jobs, referrals, field extras, incentive calculator, retention
      and branch hours now use it; core.errors messages

What changes
Database functions already refuse with short codes in the hint
("not_allowed", "amount_invalid"). Eight modules each had their own copy
of the code reader; they now share one, with the same answers. An
unknown refusal shows "Something went wrong" and is logged on the server
with its code only. Shared messages exist for not allowed, not found,
invalid value, in use and already exists.

What could go wrong
- A screen shows a different message for a refusal than before.
How we guard against it
- Each module passes its own list and error classes, so the answers are
  the same as before; unit tests cover the reader.

Can it be undone?
Yes.

Recommendation
Approve.
```
