# Tier C review card: staff see only names from their own branch (P17-M1)

From the full audit of 25 Dec 2026. Decision DL-5370. No business record is changed or removed.

```
TC-P17M1-06  ·  Staff see only names from their own branch
Area: staff_directory, announcements_readers (migration 20261227000100, DL-5370)

What changes
Staff and branch managers see names of people in their own branches
(now or before), those branches' managers, and company-wide people
such as the Owner. The Owner still sees everyone.

What could go wrong
- A name shows blank on an old order when the person had a
  company-wide role and no branch, and has lost that role since.
- A branch manager opening "who has read it" on a company-wide
  announcement sees names of their own branches and a count of the
  rest.
How we guard against it
- Drivers, teams and desk staff must be linked to a branch to work on
  its orders, and people who move to another branch keep their name on
  old orders.

Can it be undone?
Yes, by a new migration that restores the old list.

Recommendation
Approve.
```
