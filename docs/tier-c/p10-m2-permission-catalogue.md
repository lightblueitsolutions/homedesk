# Tier C review cards: permission catalogue and no privilege escalation (SaaS standard 6.1 sections 6.1 and 6.5)

Thread B of the standard 6.1 build. Decisions DL-3200 to DL-3207. Migration 20261212200000_std61_permission_catalogue.sql. Tests: 99_std61_permission_catalogue (30), 20_permissions (453), 88_earnings, 99_campaign_reports, 90_admin_screens, catalogue unit tests.

```
TC-P10M2-01  ·  The permission list now comes from the code
Phase list item: Standard 6.1, Tier C (permissions, schema)
Area: permission_keys, app.permission_scopes

What changes
The list of permissions is kept in one file in the code and copied into
the database automatically. An automatic check fails the build if the two
ever differ. Six new report permissions are added (see card 02). Field
Staff's "Redeem points for own jobs" can now be kept when the role is
copied (it was refused before).

What could go wrong
- A permission someone holds today disappears.
How we guard against it
- Loading the list again changes nothing and removes nothing; every role
  keeps every permission it had. Tested.

Can it be undone?
Yes: by a new change to the list.

Recommendation
Approve.
```

```
TC-P10M2-02  ·  Each report has its own View and Download permission
Phase list item: Standard 6.1, 6.3, Tier C (permissions)
Area: report_points, report_vouchers, report_campaigns, report_export_log

What changes
Points, offers and campaign reports each get their own "View" and
"Download" permission. "View reports" and "Download data" stay and become
"Full access to all reports" (also reports added later). Nobody gains or
loses access today.

What could go wrong
- A person sees or downloads a report they should not.
How we guard against it
- A report's View opens only that report; a Download alone opens
  nothing; branches stay limited as before; an AI assistant never gets
  these. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P10M2-03  ·  Nobody gives a role with more than they hold
Phase list item: Standard 6.5 [NN], Tier C (permissions)
Area: app.role_assignable_by_caller, Branch Manager role

What changes
A manager may give a role only if they hold every permission in it.
Before, built-in roles were an exception. Branch Managers get "Mark
incentives settled" (your 11 Dec choice), so they can still give the
Cashier role. That right also covers promoter pay in their own
locations.

What could go wrong
- A manager can no longer give a role they gave before.
How we guard against it
- Branch Managers can still give every built-in role below them. Tested.
- Custom roles copied from Branch Manager earlier do not get the new
  right; the Owner adds it if wanted (DL-3207).

Can it be undone?
Yes, but removing the right from Branch Managers is a data change.

Recommendation
Approve.
```
