# P1-M9 Tier C review card: Inter font in money and earnings screens

Pull request: #37. Styling only.

```
TC-P1M9-01  ·  Inter font in money and earnings screens, styling only
Phase list item: Design system (font change, DL-190)
Area: Money screens (look only)

What changes
You approved Inter as the font for the whole product. The money and earnings
screens show their amounts and totals in the new figure style: Inter with
digits of equal width, so amounts line up in columns. Only the font setting in
two style files changes (the money screens and the earnings screens). Nothing
else in those files changes.

What could go wrong
- Nothing in money logic, amounts, records, permissions or the database is
  touched, so no money can be wrong because of this change.
- A figure could look slightly wider or narrower than before. The width checks
  from 320 to 1920 px run on this pull request and show whether anything
  scrolls sideways.

Recommendation: Approve
Decision: Pending
```
