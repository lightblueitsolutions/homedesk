# Tier C review pack: the Organisation ID on My profile (TC-P22M4-27)

The rule is standard 8.1 §7.3: the User ID is shown "in the user's own profile, next to the Organisation ID, in small secondary text, each with a copy button". Decision DL-5942.

## What changes for the people who use HomeDesk

- My profile shows two small numbers, Organisation ID and User ID, each with a Copy button.
- The staff page and Company settings use the same button.

## What could go wrong

- Every person of a company can now read its Organisation ID. It is a name for the company, not a key: sign-in never asks for it, and support still asks for the User ID and checks who is calling.
- Nobody reads another company's ID, and no saved data changes.

## Proof

- `supabase/tests/database/99_m13_profile_ids.test.sql`: 9 tests, with another company, a visitor, a platform person and a suspended person.
- `src/core/ui/copy-button.test.tsx`, and `tests/e2e/console.spec.ts` for the pages.

## Way back

Drop `public.my_organisation_id()`; the profile then shows no Organisation ID.
