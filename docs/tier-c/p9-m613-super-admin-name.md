# Tier C review card: "Super Admin" and "Product Admin" on screens (standard 6.1 §0.1)

From Ibrahim's answer 3 (12 Dec 2026): on screens, "Owner" becomes Super Admin and HomeDesk's own staff become Product Admin; database names stay. Decision: DL-3310. Migration: 20261212300000_std61_super_admin_name.sql. Tests: 3 database tests (99_std61_super_admin_name), all unit tests.

```
TC-P9M613-01  ·  The built-in Owner role is shown as "Super Admin"
Phase list item: Standard 6.1 §0.1 and §5.6, Tier C (login and permissions: a role's name)

What changes
Every company's built-in Owner role is renamed "Super Admin", and new
companies get that name. Only the name people see changes: what the
role may do, who holds it and the handover rules stay exactly the same.
All screen texts say Super Admin instead of Owner, and HomeDesk's own
console says Product Admin instead of super admin.
A company that already renamed its Owner role, or already has its own
role called "Super Admin", keeps its names.

What could go wrong
- Someone used to "Owner" looks for the old word for a few days.
- A message or report that copies the role name shows "Super Admin".
How we guard against it
- No permission, person or setting changes; the role keeps its fixed
  internal key, which is what every rule checks. Tested.

Can it be undone?
Yes: the role can be renamed back in one step.

Recommendation
Approve.
```
