# Bills and tips: the rules in plain words

Decided by the product owner on 26 December 2026. Decision log: DL-5701 onward. The database enforces
every rule here; the screens only make them easy to follow.

## Who enters the bill

|                                          | Product delivery workspace                                                 | Service workspace                                                                                          |
| ---------------------------------------- | -------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Who enters the bill number and amount    | Office staff                                                               | The person doing the service, or office staff                                                              |
| When                                     | Before the order leaves. Dispatch is refused without it                    | Before the order can be completed                                                                          |
| Exception                                | The order is marked "No invoice", or it is a free redo visit               | The same                                                                                                   |
| What the field person can change         | Nothing: not the bill, its number, the delivery fee or an urgent surcharge | Only what they entered themselves, only until the order is completed, and never below what is already paid |
| What the field person enters at the door | How the customer paid, and a tip                                           | The bill, how the customer paid, and a tip                                                                 |

- Office staff means a person who may record payments for the whole location, not only for their own orders.
- The amount to collect always comes from the bill.
- A free delivery voucher follows its own rules: whoever may use it can still take the delivery fee off with it.
- An order that was already out when the rule started keeps going. The office can still enter its bill.
- An order that comes back to Ready is checked again before it leaves again.
- Changing the amount of a bill never rewrites it. The change is a new line with a reason and a name. A typing
  mistake in the bill number is fixed in place, and the activity log keeps both numbers.
- An order put on hold after it left is not stopped when it goes on; one put on hold before it left is.
- A tip is never part of the bill, the sales or the collection.

## When the customer pays less

- The bill stays as it is. The person at the door types a reason, and the order can then be completed.
- The rest shows on "Balance due" with the reason, the customer and the person who recorded it, until it is paid.
- Without a reason, an order with money still due cannot be completed.
- The list is for whoever may record payments for the whole location, or see all cash.

## When money is to be given back

- This happens when an order with an advance is cancelled, or when the advance was more than the bill. An advance
  above the bill does not stop the order from being completed.
- The amount shows under "Money to give back" until the office records the refund on the order. A field person
  cannot record that money went back, not even money they took themselves.
- What was put on Pay Later and is still owed, or was paid with points or prepaid credit, was never money. It is
  shown beside the amount, never given back as cash; someone who may correct payments corrects that payment. What the
  Owner wrote off on Pay Later was never paid either, so nothing goes back for it: not as money, not as points, and not off what the customer owes for another order.
- With several orders on Pay Later, money that comes in goes to the oldest one. When an order is cancelled, what was
  paid off for it goes back as money, and only what is still owed for it comes off the account (DL-5709).
- When an order is cancelled, the location's manager and the people who close its day are told at once.

## Driver pay

- Pay that depends on the bill or the delivery fee is worked out again when either changes, as long as the line
  is still "Calculated" and nobody has typed another amount. The earlier figure stays in the line's history.
- An approved or settled line never changes. A correction is a new line.
