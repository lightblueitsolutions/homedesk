# Tier C review cards: limit a person's role per location (SaaS standard 6.1 section 6.4)

Thread B of the standard 6.1 build. Decisions DL-3220 to DL-3224. Migration 20261213200200_std61_location_module_exclusions.sql. Tests: 99_std61_location_exclusions (30), whole database suite without speed files, LocationLimits and catalogue unit tests.

```
TC-P10M4-01  ·  Switch an area of a person's role off at one location
Phase list item: Standard 6.4, Tier C (permissions, schema)
Area: staff_module_exclusions (new), staff form

What changes
On the staff form, under each location the person works at, the areas
of their role appear as switches, all on. Switching one off (for
example Money at the lab centre) removes it at that location only.
It never adds anything to the role. The Owner is never limited.

What could go wrong
- Someone loses access they need at a location.
How we guard against it
- Everything is on by default; nothing changes until someone switches
  an area off, and it can be switched back on at once. Every change is
  in the activity log.

Can it be undone?
Yes: switch the area back on.

Recommendation
Approve.
```

```
TC-P10M4-02  ·  The database enforces the limit everywhere
Phase list item: Standard 6.4, Tier C (permissions, tenant separation)
Area: location helpers, about 70 database functions and 14 read or
write rules

What changes
Every area's "which locations can this person see" now leaves out the
locations where that area is switched off. This covers the lists, the
saves and the reports, not only the screens.
It applies to the locations a person works at, and also to someone who
sees every location. The money part and the loyalty part of an order
follow their own switches, unless the order is the person's own.
Company-wide things stay as they are: staff, settings, customers (with
their points, memberships and balance) and the activity log follow the
role only. "Dashboard and reports" is a switch of its own, also for
the sales they show.

What could go wrong
- A changed helper hides or shows the wrong locations.
How we guard against it
- With no switch off, every answer is identical to before: the whole
  database test suite passes unchanged. New tests prove a switched-off
  area is hidden at that location and still shown at the other, other
  areas are untouched, and the other company never sees the rows.
- One test opens every table, every read and every save on an order as a
  person limited to one location. Anything new is included by itself.

Can it be undone?
Yes: switch areas back on; the code can be rolled back.

Recommendation
Approve.
```

```
TC-P10M4-03  ·  Who may set the limits
Phase list item: Standard 6.4, Tier C (permissions)
Area: admin_save_module_exclusions

What changes
The Owner, or a manager with Manage staff, for people they manage and
only at locations they manage. Nobody can change their own. Customers,
staff and settings stay company-wide and cannot be limited.

What could go wrong
- A manager limits someone at a location they do not manage.
How we guard against it
- The database refuses it. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```
