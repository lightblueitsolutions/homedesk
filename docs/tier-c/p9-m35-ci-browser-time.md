# P9-M35 Tier C review card: more time for the browser test run

```
TC-P9M35-01  ·  Browser test job may run 40 minutes instead of 25
Area: The checks themselves (CI)

What changes
The browser test job (732 tests, one at a time) took 24 minutes 39
seconds on main at 22:26 UTC on 10 Dec 2026 and has started to hit its
25-minute limit on pull requests with every test passing (PR 135: 602
passed, then stopped by the clock). The limit becomes 40 minutes.
No test is changed, skipped or weakened.

What could go wrong
- A test that hangs takes 15 minutes longer to report.
- More GitHub Actions minutes per run only when the run is long.

Can it be undone?
Yes, one line.

Recommendation
Approve.
```
