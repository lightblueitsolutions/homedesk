# Tier C review card: orders, points and member on the patient directory

From the full prototype layout match, part D (Ibrahim chose the full match; menu stays on the left). Decisions: DL-2200 to DL-2206. Files: `supabase/migrations/20261205220000_ui_customer_list_extras.sql`, `supabase/tests/database/99_customer_list_extras.test.sql`, `src/modules/customers/` (directory screen, data door, server handler, types), the customers language file and tests.

```
TC-P3M63-01  ·  Orders, Points and Member columns on the customer directory
Phase list item: interface (approved prototype layout), read only
Area: customers and loyalty (one new database read)

What changes
The patient directory shows, for each patient on the page, how many
orders they have, their points balance and a Member chip, as in the
prototype. A new database read gives these three for one page at a
time (at most 200 patients). Nothing is stored, changed or removed,
and no permission changes.

What could go wrong
- Someone sees patients, orders or points they could not see before.
- Another company's patients leak into the answer.
- Points or the Member chip show while the company's Loyalty is off.
- The count disagrees with what the person sees elsewhere.
How we guard against it
- The read answers only for the person's own company and only for
  patients the patient list already lets them see. Orders count only
  orders the person can already open. The server checks "View
  customers" first, and the database checks again. Tested with an
  owner, reception, field staff with only their own jobs, and the
  other company's owner (gets nothing).
- Points and Member only for people who may already read points on
  the patient page, and only while Loyalty is on; otherwise the
  column and chip are left out. Tested with Loyalty off and with
  points switched off.
- Orders leave out cancelled orders and unconfirmed pending leads and
  include records merged into the patient, like the patient page.

Can it be undone?
Yes: remove the read and the columns. No data is involved.

Recommendation
Approve. Read only, same people, same figures as the patient page;
it is the prototype Ibrahim chose.
```
