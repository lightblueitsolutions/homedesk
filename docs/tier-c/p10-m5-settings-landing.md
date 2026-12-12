# Tier C review card: refused Settings link lands on an allowed screen (SaaS standard 6.1 section 8.4)

Thread B of the standard 6.1 build. Decisions DL-3230, DL-3231. No database change. Tests: frame.test.ts (3).

```
TC-P10M5-01  ·  A Settings screen you may not open sends you to one you may
Phase list item: Standard 8.4, Tier C (permissions)
Area: Settings pages (requireSetting, leaveSetting)

What changes
Opening a Settings screen without permission used to go to the home
page. Now it opens the first Settings screen the person may view, or
the home page when there is none.

What could go wrong
- Someone sees a screen they should not.
How we guard against it
- The landing screen is chosen from the same list the Settings menu
  shows, which only holds screens the person may view. Who may open,
  read or save each screen is unchanged, and the database still checks.

Can it be undone?
Yes: the code can be rolled back.

Recommendation
Approve.
```
