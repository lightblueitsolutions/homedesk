# Tier C review card: Save button reads "Saved", green tick (P16-M1)

Ibrahim's 20 Dec 2026 request: no separate "Saved." note beside Save buttons; the button itself changes and a small green tick shows at the top right of the card. Some changed screen files sit in areas the Tier C check counts as sign-in and permissions (access), money (Pay Later settings), earnings, loyalty and retention, so the pull request needs a card. Only the screens change. Server actions, one-time keys, database functions, permission checks and stored data are unchanged. No migration. Decision: DL-5140.

```
TC-P16M1-01  ·  "Saved" on the button and a green tick, on staff, roles, money and pay screens
Area: src/modules/access/ui/**, src/modules/earnings/components/RulesScreen.tsx,
      src/modules/loyalty/ui/LoyaltySettingsForm.tsx,
      src/modules/money/components/PayLater.tsx (settings screen),
      src/modules/retention/ui/RetentionScreen.tsx (screens only)

What changes
On these screens the separate "Saved." note goes. The Save button reads
"Saving…" while the server works, then "Saved" with a small green tick at
the top right of the card, then Save again. Longer messages (password
changed, retention limits) keep their words and show the tick too.

What could go wrong
- A save the server refused could look saved.
- A money or pay setting could look saved before it is.
How we guard against it
- "Saved" shows only when the screen's own success flag is true, after
  the server answers; a refusal keeps Save and shows the error. Unit
  tests cover both.
- Nothing is shown early (no optimistic updates anywhere).

Recommendation: Approve.
```
