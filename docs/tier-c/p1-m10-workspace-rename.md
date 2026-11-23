# P1-M10 Tier C review card: rename a workspace

Pull request: see the pull request that adds this file. Decision: DL-430.

```
TC-P1M10-01  ·  Rename a workspace; job number prefix fixed once jobs exist
Phase list item: Settings, Workspaces (Phase 1 section 5.1)
Area: Database schema (one new rule), settings screen

What changes
Settings, Workspaces gets an Edit button on each row. A person with "Manage
settings" (the Owner by default) can change the workspace name at any time.
Type and job number prefix can be corrected only until the workspace has its
first job. One database rule is added: the job number prefix can no longer
change once the workspace has a job (the type already had this rule).
No new permission, no new table, no data is changed.

What could go wrong
- A rename shows the new name everywhere from then on, including on the
  customer messages sent after it. Messages already sent keep the old name.
- Existing job numbers never change (they are stored on each job). Tested.
- A person without "Manage settings", or another company, cannot rename
  (row level security). Tested with both companies.
- If a company really needs a different prefix after jobs exist, they now
  have to add a new workspace instead. This protects job numbers from clashing.

Recommendation: Approve
Decision: Pending
```
