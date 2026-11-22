# Card

A bordered panel on `radius-lg`. The default container for everything that is not a full-width table.

## You provide

`title`, optional `subtitle`, optional header `actions`, the body as children, and an optional `footer` for the panel's own actions and totals.

## Rules

- A card is defined by its `line` border, not by a shadow. Only `StatTile` and floating layers carry one.
- `flush` drops the body padding — use it when the body is a `DataTable` or a list that owns its own edges.
- Header actions are `secondary` or `ghost` at `sm`. The screen's `primary` action lives in `PageHeader`.
- The footer is `surface-sunken` and right-aligned; a running total goes left in the same row.

## Don't

- Don't nest a card inside a card. Use a rule (`line`) and an `eyebrow` heading instead.
- Don't give a card a coloured left border to signal status — that is the badge's job.
