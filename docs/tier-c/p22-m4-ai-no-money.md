# P22-M4 Tier C review card: an AI app never enters money

Decision: DL-5257. Migration: 20261230950200_ai_no_money.sql (locks only, no row changes).
Tests: 99_ai_no_money.test.sql (66).

```
TC-P22M4-19  ·  An AI app never enters money, never merges or removes a customer
Area: AI assistant, permissions

What changes
A person can connect an AI app such as Claude to HomeDesk. It works with
that person's rights. From now on it can never enter or change payments,
bills, fees, cash, balances, points, vouchers, incentives or driver pay,
and it can never merge two customers or remove a customer's details.
This holds for the Super Admin's AI app too. People do these things on
the HomeDesk screen, as today. No AI app can do them today either; this
makes sure it stays so.

What could go wrong
- Somebody expects their AI app to record a payment and it refuses.
- A person on the screen is refused by mistake.
How we guard against it
- The refusal says to do it on the HomeDesk screen.
- For every one of the 28 tables the test tries both: the AI app is
  refused, and the same person on the screen is not refused by this lock.
- A new table that holds amounts fails a test until it gets the lock.
```
