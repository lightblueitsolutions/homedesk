# Tier C review pack: a Super Admin's email (TC-P22M4-29)

One change to who may change a sign-in detail. The rule is standard 8.1 §5.6: "A Super Admin's email cannot be changed in the app by anyone in the tenant." Decision DL-5941.

## What changes for the people who use HomeDesk

- A Super Admin (Owner) no longer changes their own email on their staff page. The box is locked and says what to do: add a person with the new email and use Make Owner on their page. Both confirm with a code.
- When the old email cannot be opened any more, the Product Admin moves it in the Product Admin console, on a support request, with a written reason. The company sees that it was done and why in its own Audit Trail.
- A Super Admin who has no email yet still gives the first one, once.
- An Owner handover that is waiting ends when the email of one of its two people changes, and the other person is told.
- Everybody else's email is changed on the staff page as before.

## Why

Sign-in codes go to this email, so it is the key to the whole company. A new one needs the confirmation of two people, or of the Product Admin.

## What could go wrong

- Somebody pretends to be the Super Admin and asks support to move the email. The form asks for the Organisation ID, the User ID, a fresh second step of the Product Admin and a reason, and both logs keep it.
- After the move every session, waiting code, unused link and remembered computer of that person ends. They sign in again with the new email.
- Nobody is locked out by the change: no saved row changes, and every present Super Admin signs in as before.

## Proof

- `supabase/tests/database/99_m13_super_admin_email.test.sql`: 55 tests. In the app: refused for themselves, for another Super Admin and for a manager; the first email of an account without one. In the console: every refusal, what ends, both logs, an open handover, and a sign-in with the new email afterwards.
- `src/modules/access/ui/admin/StaffForm.email.test.tsx`, `src/modules/console/pages.test.ts`, `tests/e2e/console.spec.ts`.
- One older test said "an Owner changes their own". The standard now says the opposite, so that line of `99_std_sign_in.test.sql` expects the refusal.

## Way back

Put the two functions back to their earlier text in a new migration, and drop `app.console_change_email` and the trigger `staff_profiles_email_ends_handover`. No data has to be changed back.
