# Tier C review cards: Dashboard

Cards from the dashboard thread (Ibrahim's request of 23 Nov 2026; an early, read-only part of Phase 2 section 11.1). Decisions: DL-350 to DL-356. Tests: 73 database tests (92_dashboard: who sees what, branch comparison rule, same sales as the Today board, no customer details, the Owner's access door, two companies) and a speed test at 20,000 jobs (93_dashboard_speed); 15 unit and screen tests; browser checks added for every width.

```
TC-P2M4-51  ·  Dashboard: two new permissions and one read-only database read
Phase list item: Phase 2, items 1 and 9 (permissions; branch comparison visibility)
Area: Permissions, database reads (no table or policy change)

What changes
Two new permissions: "View dashboard" and "Compare all locations". A new
database read gives one day's orders, completed and cancelled jobs and
recorded sales, per workspace of one location or per location over all
locations, each against the day before, and one location's services of
the day. The read gives out counts, totals and job numbers only: no
customer name, mobile, address or notes.

What could go wrong
- Someone sees another location's figures, or sales they should not see.
- The all-locations comparison shows to people the Owner did not allow,
  or adds up locations of different types.
- One company sees another company's figures.
- The dashboard shows a different revenue from the Today board.
- A view-only person reads jobs or customers through it.
How we guard against it
- Only the Owner, people with "View dashboard" (for their own
  locations) and branch managers (for the branches they manage) get any
  figure; receptionists, cashiers and field staff get nothing. Tested.
- The all-locations view only for the Owner, "Compare all locations",
  and branch managers the Owner allowed with the branch screen's "Managers
  who may see branch comparisons" switch (their own branches only, DL-356);
  each branch type has its own totals. Tested.
- Two companies, both directions: a branch of the other company returns
  nothing, and no figure or service crosses. Tested.
- Revenue uses the Today board's own rule; a test checks both give the
  same figure, also at 20,000 jobs.
- The view-only person still cannot read jobs, customers, invoice rows
  or payments directly (tested); the read hands out figures only.
- Speed at 20,000 jobs: slowest 19 ms (limit 500 ms).
- Branch managers can look back at any past day's revenue of their own
  branches (the Today board shows only today).

Can it be undone?
Yes. The read can be dropped and the two keys switched off on every
role; no data depends on them.

Recommendation
Approve.
```

```
TC-P2M4-52  ·  Dashboard access: the Owner gives the dashboard to custom roles
Phase list item: Phase 2, item 9 (branch comparison visibility); Phase 1 login and permissions
Area: Permissions (writes to role permissions, Owner only)

What changes
A new Owner-only settings screen, "Dashboard access". Each custom role
gets toggles for "View dashboard", "Compare all locations" and "Every
location" (See all branches). The Owner can create a view-only dashboard
role with only those permissions, then give it to a senior person on the
Staff screen. Built-in roles stay fixed.

What could go wrong
- Someone other than the Owner changes who sees the dashboard.
- The screen is used to give a role other permissions (money, staff).
- "Every location" given by mistake lets a role with other permissions
  see every branch in every screen.
- A change is not recorded.
How we guard against it
- Every change goes through one server-only database call that acts as
  the person's live session and checks again that they are the Owner;
  a branch manager is refused. Tested.
- Only the three dashboard keys are accepted; any other key, a built-in
  role, another company's role or a malformed value is refused. Tested.
- "Every location" says on screen that it applies to every screen the
  role opens. A role with it counts as an Owner-level role, so only the
  Owner can give it to a person (existing rule).
- Each change is in the activity log with who did it and the verified
  visitor address. Tested.

Can it be undone?
Yes. Every toggle can be switched back; a created role can be switched
off. Nothing is deleted.

Recommendation
Approve.
```
