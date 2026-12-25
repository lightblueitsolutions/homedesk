# Tier C review card: long lists and the company download are complete (P17-M1)

From the full audit of 25 Dec 2026. Decision DL-5350. No business record is changed or removed.

```
TC-P17M1-04  ·  Long lists and the company download are complete
Area: staff list, menu counts, company download (DL-5350, no migration)

What changes
Lists that stopped quietly at 1,000 or 2,000 rows read every row. The
Owner's full download may run for 5 minutes instead of 1.

What could go wrong
- A very large company's download could still stop early.
How we guard against it
- A complete file always ends with an end line; a background download
  comes with the reports work.

Can it be undone?
Yes, by reverting the change.

Recommendation
Approve.
```
