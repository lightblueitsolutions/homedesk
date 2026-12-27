# P22-M4 Tier C review card: the long checks run side by side

Only the checks change. No product file, no test and no database change.

```
TC-P22M4-26  ·  The long checks run in parts, at the same time
Area: The automatic checks

What changes
The database tests took up to 28 minutes of the 35 they may take. They
now run in three parts and the browser tests in two, at the same time.
The same tests run as before.

What could go wrong
- A test could be left out by the split, and nobody would notice.
- A part that did not run could count as passed.
How we guard against it
- Every part writes down which test files it really ran. The last check
  compares that with the folders: a file that ran in no part, or twice,
  makes it red.
- A part that failed, was skipped or was cancelled makes it red. Tested.
```
