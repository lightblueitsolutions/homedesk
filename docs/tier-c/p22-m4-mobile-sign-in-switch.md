# P22-M4 Tier C review card: switching mobile sign-in on

Decision: DL-5256. Migration: 20261230900050_mobile_sign_in_switch.sql (two new internal functions and one new rule on the company settings, two functions changed; no row changes).
Tests: 99_mobile_sign_in_switch.test.sql, race 37 in scripts/db-race-test.mjs, mobile-sign-in-toggle.test.tsx.

```
TC-P22M4-17  ·  Mobile sign-in goes on only when every number belongs to one person
Area: Sign-in

What changes
A company cannot switch mobile sign-in on while one of its people has a
number that is already used for sign-in elsewhere, or that two of its
people share. The switch stays off, and the page lists only that company's
own people whose number must change, with the reason. Until now it went on,
and a person at another company could lose their mobile sign-in.

What could go wrong
- The list tells one company something about another.
- A number saved in the same moment slips through.
- Somebody goes round the switch and writes the setting directly.
- A company cannot switch it on because of somebody who left.
How we guard against it
- The list has the company's own people only. It says that a number is used
  elsewhere, not by whom or where; the staff page says the same (card 14).
  Only the Super Admin gets it, for their own company (tested). A Super
  Admin can learn this way that a number is in use, as on the staff page.
- The switch and every save that brings a number into use wait for each
  other (tested with two connections at once).
- The database refuses a direct write of the setting (tested).
- Deactivated people do not count, here or elsewhere (tested).
```
