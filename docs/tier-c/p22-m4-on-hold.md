# Tier C review pack: orders on hold and orders kept for later (TC-P22M4-41)

Decisions DL-5948 and DL-5949.

## What changes for your staff

- On an order that is on hold, the first button reads "Back to …" with the stage it was held at. One press and it is there again.
- It no longer matters where the company puts On hold in its list of stages.
- The person on the road can start a held order from the phone, and Dispatch takes it off hold.
- An order kept for later is a normal order again as soon as it goes on: it can be late, people are told, and the nightly close looks at it.

## What does not change

Who may move an order. Verification cannot be skipped through On hold: an order held before it still has to pass it. An order leaves only with a person and a transport. The branch manager and the Owner take an order back one step at a time, as before. The payment, the required photo and the checklist are asked for when an order goes on, as before; not for going back to where it stood.

## What could go wrong

- An order that was kept for later and went on before this change still carries the old mark until its next step.
- If a company hides the stage an order was held at, the order goes back to the last stage before it that is still used, without the approval or the dispatch time of the hidden one.

## Proof

- `supabase/tests/database/99_m13_on_hold.test.sql`: On hold first, in the middle and last in the list; the rights of each role; another company; Verification; Dispatch, route batch, trip and phone; a hidden stage; the payment, photo and checklist rules; an outside driver; the nightly close; two people at the same moment.
- `supabase/tests/database/99_m13_kept_for_later.test.sql`: also when the alert for a late order comes.
- `tests/acceptance/m13-on-hold.spec.ts`: the order page at 360, 768 and 1280 px and the phone at 320 and 360 px.
- `92_order_uploads`: the test started an order on hold with somebody who was not on the order. That worked only because On hold stood late in the list. Somebody is put on the order now; what the test checks is the same.

## Way back

A new migration with the earlier text of the functions. No stored row changes when this goes in. A later way back leaves the orders where they are.
