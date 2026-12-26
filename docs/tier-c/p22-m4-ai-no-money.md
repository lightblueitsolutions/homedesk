# P22-M4 Tier C review card: an AI app never enters money

Decision: DL-5257. Migration: 20261230950200_ai_no_money.sql (locks only, no row changes).
Tests: 99_ai_no_money.test.sql (74).

```
TC-P22M4-19  ·  An AI app never enters money, never merges or removes a customer
Area: AI assistant, permissions

What changes
A person can connect an AI app such as Claude to HomeDesk. It works with
that person's rights. From now on it can never enter or change payments,
bills, fees, cash, balances, points, vouchers, incentives, driver pay or
the ways to pay, and it can never use "Merge" or "Remove" on a customer.
This holds for the Super Admin's AI app too. People do these things on
the HomeDesk screen, as today.
Today an AI app cannot reach payments. It could merge and remove
customers, and change the ways to pay, where its person may do that.
AI apps are switched off for every company at the moment.

What could go wrong
- Somebody expects their AI app to do one of these and it refuses.
- A person on the screen is refused by mistake.
How we guard against it
- The refusal says to do it on the HomeDesk screen.
- For every one of the 31 tables the test tries both: the AI app is
  refused, and the same person is not refused by this lock.
- A new table with an amount, points, fee, price or balance fails a test
  until it gets the lock.

What it does not do
- An AI app may still correct a customer's name, number or address where
  its person may.
```
