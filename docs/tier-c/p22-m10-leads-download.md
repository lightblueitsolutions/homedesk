# Tier C review card: downloading leads (P22-M10)

Decision DL-6422. No existing record is changed or removed. The report can be taken away again by a new migration.

```
TC-P22M10-03  ·  Leads can be read as one list and downloaded
Area: reports (migration 20270106000700, DL-6422)

What changes
The report Leads gets a fourth view, Every lead: one row for each lead
with name, phone number, status, who looks after it, where it came
from, the next call, the order it became and the note. The page All
leads has a button to it.

Who
- To read it: people who see All leads, at those branches only.
- To download it: the same people, with "Export data" as well. At
  first that is only the Super Admin.
- The link works for 24 hours, only for the person who asked. Every
  file and every opening is in the audit trail.
- When the company hides phone numbers, the list hides them too.

What could go wrong
A person with both rights can take the names and numbers of leads out
of HomeDesk. That is the purpose; the audit trail says who did it.

Recommendation: Approve.
```
