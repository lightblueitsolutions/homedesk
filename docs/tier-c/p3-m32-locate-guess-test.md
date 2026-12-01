# Tier C review card: Location link guessed-code test always differs

Test-only fix. No product code, migration, table or function changes. The pull request touches only a database test file (`supabase/tests/database/99_locate_links.test.sql`), which the merge gate treats as Tier C because it sits under `supabase/` and checks the customer location link (compliance data). Decision: DL-1820.

```
TC-P3M32-01  ·  Location link guessed-code test always differs
Phase list item: none (test fixture only); card needed only because supabase/ changes
Area: Database test 99_locate_links, test "a guessed code finds nothing"

What changes
The test makes a wrong code by putting "x" in front of the real code
without its first letter. About once in 64 runs the real code itself
starts with "x", so the "wrong" code was the real one and the page
rightly opened: the test failed although the product was right. Now
the wrong code swaps the first letter for "x", or "y" when the real
code starts with "x". It is always different and always the right
shape.

What could go wrong
- The test could become easier to pass and hide a real fault.
How we guard against it
- The assertion is word for word the same (the page says not_found),
  and the product's code check is untouched. The guess is now
  guaranteed wrong, so it tests what it always meant to test.

Can it be undone?
Yes: a test file only.

Recommendation
Approve.
```
