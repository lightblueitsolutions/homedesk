# DataTable

The order list, the payment list, the driver list. HomeDesk is mostly tables, so this one is dense, quiet, and scannable at arm's length from a CCTV-era desk.

## You provide

`columns` and `rows`. Mark money and quantity columns `numeric` (right-aligned, mono, tabular) and ID columns `code`. `render` returns a node for a cell — badges, buttons, links.

## Rules

- First column is the identifier and it is the only bold one. Everything else is `ink-secondary` until it needs attention.
- Right-align every number. A column of money that is not right-aligned cannot be scanned for the big figure.
- Six to eight columns. Past that, the extra columns belong in the row's detail panel.
- One row action menu, right-most, 48px wide. Never a row of four buttons per row.
- `dense` (40px rows, 13px) is for a monitoring screen an operator keeps open all day. Default (48px) is for working screens.
- Selected rows are `brand-soft`; hover is `surface-hover`. A row is never selected and hovered in two different colours at once.
- Always pass `empty` with the next action in it — "No orders in this stage. Create one from Reception."

## Don't

- Don't paginate under 50 rows; filter and sort instead.
- Don't colour a whole row by status. The status column already says it.
