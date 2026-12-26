# P22-M4 Tier C review card: how the checks start their test database

Only `.github/workflows/ci.yml` changes. No product file, no test and no database change.

```
TC-P22M4-18  ·  The checks start their test database in a safe order
Area: The automatic checks

What changes
Before the tests run, the checks build a throwaway database. It now starts
empty with its scheduler resting, gets every database change, and only
then the scheduler goes on where the tests need it. The network ports the
database listens on are kept free for it.

What could go wrong
- The test database could be built differently from the live one.
- A real fault could be hidden by the new order.
How we guard against it
- The same database changes run in the same order as before, and a change
  that fails still stops the check.
- No test is changed, skipped or repeated after a failure. The two jobs
  must pass with the new start before this is merged.
```
