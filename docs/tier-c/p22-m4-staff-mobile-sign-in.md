# P22-M4 Tier C review card: a mobile number that signs somebody in elsewhere is refused

Decision: DL-5254. Migration: 20261230000500_staff_mobile_sign_in.sql (one new rule on the staff table; no row changes).
Tests: 99_staff_mobile_sign_in.test.sql.

```
TC-P22M4-14  ·  The staff page refuses a number that already signs somebody in elsewhere
Area: Sign-in

What changes
Where people may sign in with their mobile number, the staff page refuses
a number that already signs in somebody at another company: when a person
is added, when their number changes and when they are re-activated. Until
now it was accepted, and then neither person could sign in with it. The rule
sits in the database, so it holds for every page that saves a number.

What could go wrong
- Somebody learns from the refusal who uses a number.
- A person who already has such a number can no longer be edited.
How we guard against it
- The message says only that the number can't be used for sign-in here.
  Someone who may manage staff can still guess that the number is in use;
  the messages for a taken username and email tell them the same today.
  Someone who may not save the person gets the same answer for a used and
  a free number (tested).
- A number that is not changed does not stop a save (tested).
- Two companies saving the same number at the same moment wait for each
  other, so only one gets it.
- Companies that have mobile sign-in off are not asked (tested).
```
