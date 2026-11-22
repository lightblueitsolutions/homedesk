# Sidebar

The left rail: the one fixed element on every HomeDesk screen, and the only place a user chooses where to go. It is dark in both themes, 248px open and 64px collapsed, and it holds a branch switcher, a filter box, grouped destinations, one level of children, a footer and the signed-in user.

## You provide

`product` — `{ name, mark, wordmark }`: the mark as a 28px node and `wordmark` as the reversed wordmark SVG, so the rail carries the real lockup rather than typed text. `groups` — an array of `{ id, label, defaultOpen, items }`. Each item is `{ id, label, icon, count, alert, items }`. Icons are 20px nodes (`Icon` or any Lucide node). `activeId` and `onNavigate` are yours to hold; the rail keeps only its own open/collapsed/filter state unless you pass `collapsed`.

## Rules

- Group by **what the user is doing**, never by database table: Workspace, Departments, Field, Money, Insight. Five groups or fewer; rename them to the tenant's own words.
- **Departments are the tenant's trades, whatever the industry** — Plumbing and Electrical for a home-services company, Kitchen 1 and Catering for a restaurant chain, Pickup and Press for a laundry, Counter and Wholesale for a pharmacy chain. Render what the tenant configured; never ship a default list, and never let an industry noun into the code.
- Seven items to a group at most. Past that, nest one level — never two. A destination that needs a third level is a tab on its own page, not a rail item.
- Put the branch switcher at the top, above everything a branch scopes. A single-branch client gets no switcher at all.
- Keep `searchable` on past about ten destinations. Filtering is how a receptionist with twenty items finds one without reading.
- `count` is live work waiting on someone. Omit it at zero — a rail of grey zeros teaches people to stop reading counts. `alert` is for counts that cost money or trust: unpaid, overdue, unverified handover.
- The active item carries three signals at once — the `brand` indicator bar, the `rail-raised` ground and a 650-weight label. Never ship an active state that is colour alone.
- Role decides the rail. A driver or technician sees Dispatch and nothing else; a receptionist sees no revenue. Filter `groups` by permission before passing them in — never render a destination disabled.
- Collapse is a user's choice, not a breakpoint. Persist it per user and leave the labels as `title` tooltips.

## Don't

- Don't put page actions in the rail. "New order" belongs in `PageHeader`.
- Don't colour rail items by department. The rail's only colours are `rail-ink`, `rail-ink-muted`, `brand` on the active item and `danger` on an alert count.
- Don't let the rail scroll the footer away — the user block and Settings stay pinned.
