# Tier C review card: perceived performance, screens only (P15-M1)

Standard 8.1 section 25 work (pull requests 228 to 240, merged into 228). Some changed screen files sit in areas the Tier C check counts as sign-in and permissions (access), money, earnings and loyalty, so the combined pull request needs a card. Only the screens change: buttons show busy words at once and cannot be pressed twice, and loading shapes show while data arrives. Server actions, database functions, permission checks and stored data are unchanged. No migration. Decisions: DL-4900..4922.

```
TC-P15M1-01  ·  Busy buttons and loading shapes on sign-in, staff, money and pay screens
Area: src/modules/access/ui/**, src/modules/earnings/components/**,
      src/modules/loyalty/ui/LoyaltySettingsForm.tsx,
      src/modules/money/components/CashOverviewScreen.tsx (screens only)

What changes
Sign-in, codes, new password, staff access actions, roles, branches,
company settings, earnings, loyalty settings and cash overview buttons
show "Saving…" style words at once with a spinner and cannot be pressed
twice. Nothing is ever shown as saved before the server confirms it.

What could go wrong
- A button could stay busy if the server never answers.
- A money or pay figure could look saved before it is.
How we guard against it
- Busy ends when the server answers or fails; unit tests cover it.
- No change is ever shown early (no optimistic updates anywhere).

Recommendation: Approve.
```
