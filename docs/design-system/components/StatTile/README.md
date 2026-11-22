# StatTile

One number, named, with the comparison that makes it mean something. The dashboard's unit of measure.

## You provide

A pre-formatted `value` — the tile does not format currency or group digits, because the branch's locale and rounding are the caller's decision — plus `label`, and optionally `unit`, `delta` and a `caption`.

## Rules

- Three or four tiles across, never more. A dashboard that needs ten numbers needs a table.
- `metric` is mono and tabular, so a row of tiles aligns on the decimal.
- A `delta` needs a stated baseline in the caption ("vs. same day last week"). A percentage with no baseline is decoration.
- Up is not automatically good. `delta.direction` sets the arrow and the colour; for a figure where falling is the win (outstanding, time to delivery), pass `direction: "down"` on the good news and say so in the caption.
- The caption carries the breakdown an owner reads next: cash versus UPI, how many orders, which departments.
