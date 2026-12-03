# Tier C review card: everyone's left menu starts light

From the approved-look foundation (PR 98). Ibrahim chose "Everyone starts light" on the decision card in the approved-look thread on 3 Dec 2026 (card cmsg_018iPxArNKZrka8CPzWioQG11S6CTd1xN9uPC4ZJWqj53N). Decision: DL-2007. Migration: 20261205010000_ui_light_menu_start.sql. Tests: the left menu checks in 90_first_entry and 99_landing_page, turned round for the new starting colour (same checks, the other colour).

```
TC-P3M43-01  ·  Everyone's left menu starts light
Phase list item: interface (approved look), schema and stored data
Area: staff_profiles.rail_tone

What changes
New people start on the light left menu instead of the dark one.
Everyone now on the dark menu is moved to light once. Anyone can
still pick dark on My profile, the same way as before.

What could go wrong
- Someone who chose dark on purpose finds the light menu.
- The change touches other people's data or other settings.
- A person can then change someone else's menu colour.
How we guard against it
- It is one switch back on My profile; nothing else about the person
  changes. Every change is written to the activity log.
- The change touches only the menu colour column; nothing else is
  updated. Tested: a person picks dark, it is saved for them only.
- The own-choice guard is unchanged: a direct update of someone
  else's colour is still refused or changes nothing. Tested.

Can it be undone?
Yes: each person can pick dark again, and the starting colour can be
set back with one small change.

Recommendation
Approve. Ibrahim already chose this on the decision card.
```
