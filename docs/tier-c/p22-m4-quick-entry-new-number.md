# P22-M4 Tier C review card: Quick Entry for a new number

Decision: DL-5940. Migration: 20270104900000_m4b_quick_entry_new_number.sql (one column with a fixed default, a mark for customers without a name; no existing row gets another value).
Tests: 99_m4b_quick_entry_new_number.test.sql, 99_booking.test.sql, tests/acceptance/quick-entry.spec.ts.

```
TC-P22M4-25  ·  A Quick Entry saves from a new mobile number alone
Area: Orders and customers

What changes
A Quick Entry for a number HomeDesk does not know yet was always refused,
because the customer's name was missing and the panel did not ask for it.
Now it saves. The customer is called "New Customer", in the company's own
word, until somebody gives the name; then the name takes its place by
itself. Messages say "Hello Customer" until then, and the booking page
asks for the name. The panel has a name box that may stay empty. A first
entry still asks for the name.

What could go wrong
- Customers stay "New Customer" when nobody types the name later.
- A mistyped number makes a new customer.
How we guard against it
- The name box is in the panel, and the customer page changes the name.
- Wrong numbers are refused, and the check for a double order stays.
```
