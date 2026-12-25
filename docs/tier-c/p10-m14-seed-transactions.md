# Tier C card: seed files run in one transaction each (standard 6.1 §14)

## TC-P10M14-01 · Seed files wrapped in begin/commit

**What changes:** each of the seven seed files under `supabase/seed/` now starts with `begin;` and ends with `commit;`. Nothing inside them changes.

**Why:** §14 asks every data script to run in one transaction, so a failure part-way leaves nothing half-loaded.

**What could go wrong:** nothing for the live product: seed files never run on the hosted database automatically, and the Demo rows there were loaded long ago. CI runs them twice on a fresh database; both runs pass locally.

**Recommendation:** Approve.

**Not done here (DL-3662):** the seed files hold made-up names and phone numbers for the demo and test companies. They are invented, not real people, so they stay in the repository; real personal data must never be put in a seed file.
