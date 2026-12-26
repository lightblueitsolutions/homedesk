# P22-M4 Tier C review card: a first entry with a wrong workspace

Decision: DL-5937. Migration: 20270101920000_m4b_entry_workspace.sql (one function, no row changes).
Tests: 99_m4b_entry_workspace.test.sql.

```
TC-P22M4-22  ·  A first entry with a wrong workspace is refused
Area: Orders

What changes
A first entry that names a workspace which is not one of the company's
own is refused, and nothing is made. Before, it was answered "ok" and no
order was made. The screen never offers such a workspace, so nothing
changes for staff.

What could go wrong
- A right entry is refused.
How we guard against it
- An entry with the company's own workspace is tested beside the wrong
  ones, also with the same workspace named twice, and the whole database
  suite passes.
```
