# Tier C review cards: Membership packages and prepaid balance (Phase 3 step 5)

Cards from the Phase 3 loyalty thread (P3-M2; Phase 3 section 6 and Tier C list item 5). Decisions: DL-987 to DL-989 and DL-991 to DL-999. Tests: 100 database tests for memberships (97_memberships: the Prepaid Balance mode, packages and their refusals, selling with split lines that must add up, no direct writes, spending a balance across two packages ending first first, never more than is left, final payment only, never a tip, giving back by correction, cancel and invoice cut, no cash refund of a balance, visits used once on Completed covered jobs and given back, extension by the Owner only, nightly expiry, the shared wallet page and its expiry, reads for each role and for another company), the payment-mode and schema tests updated, and 20 unit and screen tests.

```
TC-P3M2-12  ·  Selling a membership package
Phase list item: Phase 3, Tier C item 5; section 6.1, 6.2
Area: Money without a job

What changes
Settings, Membership packages: a package gives visits, a prepaid
balance, or both, for a price and a number of days. "Sell
membership" on Customer 360 takes the money at once, in one or more
modes, as payment lines with no job (DL-988). They count in cash in
hand and the day close like any payment.

What could go wrong
- A sale is recorded without the money, or for less than the price.
- A sale is put on Pay Later, points or another prepaid balance.
- Changing a package changes what customers already bought.
How we guard against it
- The lines must add up to the price, checked when the sale is
  saved; nothing can write a sale except "Sell membership". Tested.
- Only modes that are money now are accepted. Tested.
- Each sale keeps its own copy of the terms. Tested.

Can it be undone?
Not in HomeDesk: a sale line is never corrected (DL-988). The Owner
answers a wrong sale outside HomeDesk until Ibrahim decides otherwise.

Recommendation
Approve, and confirm DL-988.
```

```
TC-P3M2-13  ·  Spending a prepaid balance on a bill
Phase list item: Phase 3, Tier C item 5; section 6.2
Area: Money (payments)

What changes
A new built-in payment mode, Prepaid Balance, never cash-like
(DL-987). It pays the final payment from the customer's live
packages, the one ending first first (DL-991).

What could go wrong
- More is spent than the customer has, or two desks spend the same
  balance at once.
- A cancel or a lower invoice turns the balance into cash.
How we guard against it
- The customer's wallets are locked in a fixed order (as Pay Later
  does) and the balance of each package is checked on every entry.
  Tested, including two desks paying 800 each from a 1,000 balance
  at the same moment: the second waits and is refused, 200 stays.
- The part above the bill goes back to the packages first; a cash
  refund of it is refused. Tested.
- Money given back after a package has ended never goes back to
  that package (it could not be spent and would expire): the bill
  stays over-paid and is refunded as money (DL-1730). Tested for a
  cancel, an invoice cut and a minus correction.

Can it be undone?
Yes, while the package is live: a minus correction gives the
balance back. After it ends, the part is refunded as money.

Recommendation
Approve.
```

```
TC-P3M2-14  ·  Using membership visits
Phase list item: Phase 3, Tier C item 5; section 6.2
Area: Jobs

What changes
On a Completed job of a covered workspace, one visit is used from
the package ending first (or one the person picks), once per job.
It can be given back with a reason (DL-992).

What could go wrong
- A visit is used twice on one job, or beyond the bundle.
- A visit is used for another customer or workspace.
How we guard against it
- Checked in the database with the package locked. Tested.

Can it be undone?
Yes: "Give the visit back".

Recommendation
Approve.
```

```
TC-P3M2-15  ·  Extension and nightly expiry
Phase list item: Phase 3, Tier C item 5; section 6.2
Area: Memberships

What changes
The Owner can move a live package's end date later, with a reason
(DL-993). The night after the end date, unused visits and the
prepaid balance left expire (DL-994).

What could go wrong
- Staff keep a package alive by changing its end date.
- A balance expires twice, or a package never expires.
How we guard against it
- The end date moves only through the Owner's "Extend"; any other
  change is refused. Tested.
- Expiry writes each entry once. Tested.

Can it be undone?
No: both are append-only entries.

Recommendation
Approve.
```

```
TC-P3M2-16  ·  The shared wallet page
Phase list item: Phase 3, Tier C item 5; section 6.3
Area: Customers (outside the company)

What changes
"Share wallet" makes a 7-day link to a read-only page: first name,
points, prepaid balance, Pay Later, live memberships and free
delivery (DL-995, DL-997). The person sends it themselves.

What could go wrong
- Someone guesses a link, or a link shows another customer.
- A link keeps working for ever.
How we guard against it
- A long random code; only its fingerprint is kept. The page shows
  only that customer's wallet. Tested.
- The page says "expired" after 7 days. Tested.

Can it be undone?
The link ends after 7 days.

Recommendation
Approve.
```
