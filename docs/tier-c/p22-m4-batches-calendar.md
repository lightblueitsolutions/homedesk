# Tier C review pack: route batches and the Appointments calendar (TC-P22M4-42)

Decisions DL-5950 and DL-5951. Two functions that only read are changed.

## What changes for your staff

- Route batches: an order for a later day stands in a batch of its own that says "For" and the day. Those that go now come first. An order whose cancellation waits for an answer is not offered.
- Appointments: a booking stays visible when its day becomes a holiday or the hours get shorter, also in the middle of it. It is marked "Outside the opening hours".

## What does not change

Who sees the orders and the bookings. What can be booked. How a batch is made: at most 8 orders within 3 km.

## What could go wrong

- A branch that sends out tomorrow's orders the evening before finds them in their own batch now, further down the page.

## Proof

- `supabase/tests/database/99_m13_batches_calendar.test.sql`, with another company.
- `tests/acceptance/m13-batches-calendar.spec.ts` at 360, 768 and 1280 px.

## Way back

A new migration with the earlier text of the two functions. No stored row changes.
