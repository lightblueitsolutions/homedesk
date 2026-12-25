# Tier C review card: hold dispatch until the advance is paid (P17-M1)

From the full audit of 25 Dec 2026. Decision DL-5340. No business record is changed or removed.

```
TC-P17M1-03  ·  Hold dispatch until the advance is paid
Area: workspaces, order stage moves (migration 20261227000200, DL-5340)

What changes
A new switch per workspace, off by default. When the Owner turns it
on, an order marked "Advance" cannot be dispatched or started until
a payment is recorded. Staff see "Take the advance before this order
leaves."

What could go wrong
- With the switch on, an urgent order waits because nobody recorded
  the advance.
- Staff who may change how an order is paid can switch it to pay on
  delivery, and it leaves unpaid.
How we guard against it
- Off until the Owner turns it on. Completing, cancelling, putting on
  hold and pay-on-delivery orders are never held. Every payment
  choice is kept with who made it.

Can it be undone?
Yes, turn the switch off.

Recommendation
Approve.
```
