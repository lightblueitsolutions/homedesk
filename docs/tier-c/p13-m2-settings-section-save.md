# Tier C review card: Settings sections save on their own (P13-M2)

Ibrahim, 13 Dec 2026: "the settings items are not saving, one save button on bottom only". The Company settings screen file sits in the access module, which the Tier C check counts as sign-in and permissions, so it needs a card. Only the screen changes; the server action, the database function, the permission checks and the stored data are unchanged. Decisions: DL-4720..4722. No migration.

```
TC-P13M2-01  ·  Each Company settings section has its own Save
Area: src/modules/access/ui/admin/CompanySettingsForm.tsx (screen only)

What changes
The six company sections (Support contact, Registered address,
Country and formats, Names, Sign-in, Work rules) each get their own
Save under their boxes, with "Saved.", "Not saved yet" or the reason
for a refusal beside it. A section sends only its own boxes over what
is already saved.

What could go wrong
- A section could send an old value for another section's box.
- Who may change company settings could change.
How we guard against it
- Each save starts from the values last saved, and the browser test
  (tests/acceptance/settings-save.spec.ts) saves every section,
  reloads and checks screen and database.
- The same server action and database function run as before: only
  the Owner can save, checked on the server and in the database.

Can it be undone?
Yes: revert the pull request; no data or rules change.

Recommendation
Approve.
```
