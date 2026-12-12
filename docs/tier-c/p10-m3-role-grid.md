# Tier C review cards: Role Master grid (SaaS standard 6.1 section 6.3)

Thread B of the standard 6.1 build. Decisions DL-3210 to DL-3214. Migration 20261212200100_std61_role_grid.sql. Tests: 99_std61_role_grid (17), 90_admin_screens, role-grid and RoleGrid unit tests (30), width check at 1440/1024/768/390/320 px.

```
TC-P10M3-01  ·  New role screen with the permission grid
Phase list item: Standard 6.3, Tier C (permissions, schema)
Area: roles (description, access_saved_at), admin_save_role, admin_roles_overview

What changes
Roles are made in two steps: Details, then Access. Access is a grid of
switches by module (Full access, View, Create, Edit, Delete, Approve,
Export, Manage, the module's own columns, More permissions), then other
switches, then reports. Turning on anything in a row turns its View on.
Partly-on shows "Some". Items added after a role was saved show "New".

What could go wrong
- Saving a role gives or removes access by mistake.
How we guard against it
- The screen shows exactly what the role holds; saving sends only
  known permissions; the database checks every one again. Re-saving an
  unchanged role changes nothing. Tested.

Can it be undone?
Yes: edit the role again.

Recommendation
Approve.
```

```
TC-P10M3-02  ·  Duplicate a role; the Owner role is never duplicated
Phase list item: Standard 6.3, Tier C (permissions)
Area: admin_save_role, admin_copy_role

What changes
Every role has Duplicate: New Role opens filled in with that role's
access and "(copy)" in the name; nothing is saved until you press
Proceed. The Owner role cannot be duplicated.

What could go wrong
- Someone makes a second Owner-like role.
How we guard against it
- The database refuses it on every path. Tested.

Can it be undone?
Yes: switch the copy off.

Recommendation
Approve.
```
