# Tier C review cards: Vouchers, coupons, flash sales and VIP (Phase 3 step 4)

Cards from the Phase 3 loyalty thread (P3-M2; Phase 3 section 5 and Tier C list item 4). Decisions: DL-941 to DL-945 and DL-978 to DL-986. Tests: 91 database tests for vouchers (97_vouchers: making vouchers and their refusals, who may apply, budget, per-customer limit, typed codes, minimum bill and the percentage cap, coupons used once and freed by a cancel, flash-sale days and the end minute, VIP by hand and automatic, voucher and points both ways, free delivery, removing with a reason, reads for each role and for another company), one two-connection race check (two applies at the last of a budget), and 24 unit and screen tests.

HomeDesk checks and records a voucher. The discount itself is given in the company's billing software, and the invoice typed into HomeDesk is the amount after discount (assumption 03-5). So no voucher changes a bill, a payment or a balance in HomeDesk.

```
TC-P3M2-07  ·  Making vouchers and coupon codes
Phase list item: Phase 3, Tier C item 4; section 5.2
Area: Discounts (settings)

What changes
Settings, Vouchers and coupons: % off (with a maximum), an amount
off, or free delivery; minimum bill; workspaces and branches; who
can get it (everyone, VIP, new customers, named customers); how it
is applied (staff pick, automatic, a typed code, single-use
coupons); start and end; flash-sale days and hours; budget, total
uses and uses per customer; which roles may apply it. Coupon codes
are made in batches and downloaded as a CSV file.

What could go wrong
- Someone without the right makes a generous voucher.
- Two vouchers share a code, so the wrong discount is given.
- Coupon codes leak to staff who should not see them.
How we guard against it
- Only "Create and change vouchers" (the Owner by default) can
  make or change a voucher or make codes. Checked in the database.
  Tested.
- A code is unique in the company across vouchers and coupons,
  even switched-off ones (DL-984). Tested.
- Coupon codes are readable only by voucher managers, like the
  table itself. Tested.
- Every change is in the activity log with the visitor address.
  Tested.

Can it be undone?
Yes: switch the voucher off or change it. A coupon stays a coupon
and a used voucher keeps its kind (DL-982).

Recommendation
Approve.
```

```
TC-P3M2-08  ·  Applying a voucher to a job
Phase list item: Phase 3, Tier C item 4; sections 5.2 and 5.3
Area: Discounts on jobs

What changes
On the job sheet, staff pick a voucher that fits the job (an
automatic one comes already chosen, DL-942) or type the customer's
code, type the bill before discount, and apply. HomeDesk shows the
amount to give off in the billing software. One voucher per job
(DL-943).

What could go wrong
- A voucher is given outside its days, hours, workspaces, branches
  or customers.
- A role not allowed gives a voucher.
- The discount shown is more than the voucher allows.
How we guard against it
- The database checks, on every apply: who may apply (DL-982), on
  or off, start and end, flash-sale day and hour to the minute in
  the company's time zone (DL-981), workspace and branch, VIP, new
  or named customer, the minimum bill, and points on the job
  (DL-980). Tested, including Saturday 5 to 7 PM refused at 7:01.
- Percent off is held to its maximum, an amount off never passes
  the bill, free delivery equals the bill's delivery fee (DL-945,
  DL-983). Tested.
- Free delivery also turns the bill's delivery fee off in HomeDesk
  (a new fee row, amount 0), so the driver and the cash count do
  not expect it; while the voucher is on, the fee cannot be charged
  again (DL-1720). Tested.
- The bill before discount can never be less than the invoice
  already recorded on the job (DL-1722). Tested.
- A connected AI assistant never applies a voucher (DL-1721).
  Tested.
- Nobody signed in can write a voucher use directly. Tested.

Can it be undone?
Yes: "Remove voucher" with a reason while the job is open.

Recommendation
Approve.
```

```
TC-P3M2-09  ·  Budget and use limits
Phase list item: Phase 3, Tier C item 4; section 5.4
Area: Discounts (money given away)

What changes
A voucher's budget, total uses and uses per customer are counted
from its uses less its releases.

What could go wrong
- Two staff apply the last of a budget at the same moment and both
  get through, so more is given than the budget.
- A customer uses a once-only voucher twice through a merged
  record.
How we guard against it
- Applies of one voucher run one after the other (the voucher is
  locked while one is checked), and a use that would pass the
  budget is refused in full (DL-944). Tested, and a two-connection
  race check shows the second apply waits and is refused.
- Per-customer counts include merged records (DL-985). Tested.

Can it be undone?
Yes: raise the budget or limit on the voucher.

Recommendation
Approve.
```

```
TC-P3M2-10  ·  Releasing a voucher, and coupon codes coming back
Phase list item: Phase 3, Tier C item 4; section 5.3
Area: Discounts on jobs

What changes
A cancelled job releases its voucher, and "Remove voucher" does the
same with a reason. The use and its budget come back; a coupon code
becomes usable again (DL-978).

What could go wrong
- A release is written twice, giving back more budget than was
  used.
- A used coupon code is freed by hand and handed out again.
How we guard against it
- A use is released at most once and a release must match its use
  exactly; uses and releases are never edited or deleted. Tested.
- A used code can be freed only by a release through the voucher
  action. Tested.
- Releasing a free-delivery voucher puts the delivery fee back as a
  new fee row, unless a job of the bill is already Completed
  (then a money correction changes the fee) (DL-1720). Tested.

Can it be undone?
Apply the voucher again while the job is open.

Recommendation
Approve.
```

```
TC-P3M2-11  ·  VIP by hand and automatic VIP
Phase list item: Phase 3, Tier C item 4; section 5.3
Area: Customers

What changes
Customer 360 shows VIP and VIP since; people with "Set VIP" (the
Owner and branch managers by default) switch it. Every night,
customers with recorded sales above the company's amount in 12
months become VIP (DL-979). The amount is on the Loyalty points
settings page.

What could go wrong
- Staff make a friend VIP to unlock VIP vouchers.
- The nightly run switches VIP off for a customer a manager chose.
How we guard against it
- VIP changes only through "Set VIP" or the nightly run; any other
  change is refused in the database (DL-941). Tested.
- The nightly run only switches VIP on. Tested.

Can it be undone?
Yes: switch VIP off on Customer 360.

Recommendation
Approve.
```
