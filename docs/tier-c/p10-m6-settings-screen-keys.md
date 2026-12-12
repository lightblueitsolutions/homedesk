# Tier C review cards: one permission per Settings screen (SaaS standard 6.1 sections 8.5 and 8.6)

Thread B of the standard 6.1 build. Decisions DL-3240 to DL-3243. Migration 20261212200300_std61_settings_screen_keys.sql. Tests: 99_std61_settings_keys (24), 20_permissions (845), whole database suite without speed files, maySetting, catalogue and grid unit tests.

```
TC-P10M6-01  ·  Settings screens get their own View, Create/Edit and Delete
Phase list item: Standard 8.5, Tier C (permissions, schema)
Area: permission catalogue, app.may_setting

What changes
22 Settings screens (Stages, Vouchers, Delay alerts and the rest) now
have their own permissions. You can let a role use one screen without
giving it all of Company settings.

What could go wrong
- Someone gains or loses a screen by accident.
How we guard against it
- The new permissions only add. Everyone keeps exactly what they had:
  no role is changed, the older permissions still give the same
  screens, and the Owner still has everything. Tested.

Can it be undone?
Yes: switch the new permissions off in the role.

Recommendation
Approve.
```

```
TC-P10M6-02  ·  The database checks each screen's own permission
Phase list item: Standard 8.5, Tier C (permissions)
Area: about 32 database functions and 27 table rules

What changes
Each of those screens' saves and lists asks "may this person use this
screen" instead of "do they have Company settings".

What could go wrong
- A save is refused for someone who could do it before.
How we guard against it
- The question includes the older permission, so the answer is the same
  for everyone today. The whole database test suite passes unchanged,
  and new tests prove one screen's permission opens only that screen
  and never another company's data.

Can it be undone?
Yes: the code can be rolled back.

Recommendation
Approve.
```

```
TC-P10M6-03  ·  Booking link: the screen's own Create/Edit covers its company part
Phase list item: Standard 8.5, Tier C (permissions)
Area: booking link settings

What changes
The booking link's company-wide part was the Owner's alone. Someone
given the Booking link screen's own Create/Edit can now change it too.
Company settings alone still does not give it.

What could go wrong
- A role you build gets more of the booking link than you meant.
How we guard against it
- Only if you give that role Booking link Create/Edit. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```
