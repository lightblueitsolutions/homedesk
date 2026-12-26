# Tier C review card: merging customers (P21-M2)

Decision DL-5422. No stored record is changed. It is undone by a new migration that puts the old function back.

```
TC-P21M2-11  ·  Merge two customers when one has a map point
Area: customers, app.stays_on_merge (migration 20261228000800, DL-5422)

What changes
Two records of the same customer can be merged also when an address
of the one that goes away ever got a map point. Until now that was
refused. The history of the map point stays with the old record and
is still found through the address, which moves to the kept customer.
Who may merge is the same as before.

What could go wrong
Nothing is lost: when the customer is removed later, every point in
that history is erased too.

Recommendation: Approve.
```
