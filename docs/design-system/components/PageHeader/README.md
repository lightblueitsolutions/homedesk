# PageHeader

The top of every page: where you are, what this page is, the live numbers, the page's actions, and the tabs that filter it.

## You provide

`title`, optional `breadcrumbs` (branch, then department, then page), a `meta` row, `actions`, and a `Tabs` element.

## Rules

- One `primary` action per header, and it creates the thing the page is about.
- The `meta` row is the page's pulse — counts, the branch code, the freshness of the data. Separate items with the `hd-sep` rule, not with bullets.
- Breadcrumbs name the branch first, because a multi-branch owner needs to know which branch they are looking at before anything else.
- The header's bottom rule is the tab strip's rule. Do not add a second one.
- On scroll, the header may stick with `shadow-raise`. It gains no other treatment.
