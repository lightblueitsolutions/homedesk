# Tier C review cards: Sign-in Rules screen in Settings (SaaS standard 6.1, sections 5.3, 5.5, 8)

Cards from P61-M15 (standard 6.1 step 2, thread A). Decisions: DL-3140 to DL-3142. No database change: the screen uses the sign-in rules, mobile switch and device list already approved in TC-P61M12 and TC-P61M14. Tier C only because the files sit in the access (login) module.

```
TC-P61M15-01  ·  Sign-in Rules screen in Settings
Phase list item: Standard 6.1 sections 5.3, 5.5, 8, Tier C (login screens)
Area: /settings/sign-in, Organisation Profile

What changes
A new Settings screen, "Sign-in Rules" (Rule Settings, General),
for the Super Admin only. It holds: automatic sign-out after
1 hour to 30 days (typed as hours or days), an optional daily
sign-out time, the mobile-number sign-in switch, and everyone's
signed-in devices with "Sign out" on each. The automatic sign-out
box and the mobile switch leave Organisation Profile, which now
points to the new screen.

What could go wrong
- Saving Organisation Profile from an old tab puts back an old
  sign-out time.
How we guard against it
- Organisation Profile no longer sends the sign-out time; the
  server keeps whatever is stored and ignores a value from an old
  tab. Other staff cannot open the
  screen, and the database still refuses them. Tested.

Can it be undone?
Yes: no data changes; the screen can be moved back.

Recommendation
Approve.
```
