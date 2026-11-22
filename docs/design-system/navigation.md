# Navigation

The rail is the product's organising idea, so it gets its own rules. Everything here is enforced by `Sidebar`; this page is why.

## The shape

```
Branch switcher          Anna Nagar · AN-01     ← scopes everything below it
Filter                   Jump to…

WORKSPACE                Dashboard · Reception · Orders ▸
DEPARTMENTS              one row per configured department
FIELD                    Dispatch board · Drivers · Zones
MONEY                    Payments · Cash handover · Incentives
INSIGHT                  Reports

Settings
Signed-in user
```

Five groups, in that order: today's work, the departments doing it, the delivery that follows, the money it produces, the view an owner takes of all of it. A client renames the groups to their own words; nobody adds a sixth.

## Rules

- **Scope before destination.** The branch switcher sits above every group, because a multi-branch owner has to know which branch — outlet, kitchen, store, depot, centre — they are reading before anything else. Single-branch tenants get no switcher, and the rail starts at the filter box.
- **Departments are data, not design.** The Departments group renders whatever the tenant configured, in their order, with their names, up to the platform's ten. A home-services company fills it with Plumbing, Electrical, Appliance repair, Deep cleaning; a restaurant chain with Kitchen 1, Kitchen 2, Catering, Takeaway; a laundry with Pickup, Wash, Press, Delivery; a pharmacy chain with Counter, Delivery, Wholesale. Never ship a hard-coded department list, and never let an industry noun reach the code.
- **One level of nesting, ever.** `Orders` may open `All orders / Awaiting advance / Unpaid`. If something needs a third level, it is a tab on its own page.
- **Seven items to a group.** Past seven, split the group or nest.
- **Counts mean work waiting on a person.** Omit a count at zero. Mark it `alert` only when money or trust is at stake — unpaid, overdue, unverified handover. A rail where everything is red teaches staff to ignore red.
- **Role decides the rail.** Filter `groups` by permission before rendering. A field worker's rail is Dispatch and their own jobs; a receptionist's has no Money group; an owner's has everything and defaults to Insight. Never render a destination the user cannot open.
- **Collapse is the user's.** Persist it per user, not per device and not per breakpoint. Labels become `title` tooltips and counts become corner pills; nothing else changes.
- **Filter over memory.** Keep `searchable` on past ten destinations. Typing two letters is faster than reading twenty rows, and it is the one interaction a new staff member discovers without being shown.

## Active state

Three signals at once, because one is never enough on a dark rail read across a room: the `brand` indicator bar at the left edge, the `rail-raised` ground, and a 650-weight label. A sub-item drops the bar and turns `brand` instead — it is already inside an open parent.

## What never goes in the rail

Page actions, filters, date ranges, exports, notifications, anything that changes what is on screen rather than which screen you are on. The rail answers one question — where am I going — and it answers it the same way on every screen, in every industry, for every tenant.
