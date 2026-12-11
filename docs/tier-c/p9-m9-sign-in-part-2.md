# Tier C review cards: Sign-in part 2 (SaaS standard v4.1 step 9, sections 5.2, 5.3, 5.6, 7.1)

Cards from P9-M9 (standard v4.1 step 9, approved for build by Ibrahim on 10 Dec 2026). Decisions: DL-2880 to DL-2895. Migration: 20261211710000_std_sign_in_part2.sql. Tests: 96 database tests (99_std_sign_in), updated admin-screen, catalogue, separation, permission and rule tests, and unit tests for the Owner-role check.

```
TC-P9M9-01  ·  Ask for a new password
Phase list item: Standard v4.1 section 5.2, Tier C (login)
Area: staff_profiles.force_password_reset, sessions, new-password screen

What changes
"Ask for a new password" on a staff page. On every device the
person's next screen asks them to choose a new password (not the old
one) before anything else. The request can be cancelled.

What could go wrong
- The person keeps working without changing it.
- A manager uses it against someone above them.
How we guard against it
- Until the new password is saved their session reads no data at
  all. Only people allowed to issue reset links can ask, never for
  the Owner (only the HomeDesk super admin can). Tested.

Can it be undone?
Yes: cancel the request.

Recommendation
Approve.
```

```
TC-P9M9-02  ·  Forgot password by email code
Phase list item: Standard v4.1 section 5.2, Tier C (login)
Area: My profile password change

What changes
"Forgot password?" signs the person in with an email code, then My
profile opens, where for 15 minutes they can set a new password
without the old one. Only in companies that let staff change their
own password and do not use "password + email code"; otherwise a
manager sends a reset link, as today (DL-2895).

What could go wrong
- Someone with access to the person's email takes over the account.
How we guard against it
- That is the same trust every email reset gives; the code goes only
  to the email on the account, works once, 3 tries, 10 minutes. The
  change is logged with the connection's address. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M9-03  ·  Suspend an account
Phase list item: Standard v4.1 section 7.1, Tier C (permissions)
Area: staff_profiles.status 'suspended', suspend / end suspension

What changes
A new state between Active and Deactivated: "Suspended", with a
reason. The person is signed out at once and cannot sign in until the
suspension ends. Screens now call Disabled "Deactivated" and a person
never signed in "Invited".

What could go wrong
- A manager suspends the Owner.
- A suspended Owner leaves the company with no Owner.
How we guard against it
- Only the HomeDesk super admin can suspend an Owner. A suspended
  Owner does not count as the company's last Owner. Reasons go to
  the activity log. Tested.

Can it be undone?
Yes: "End suspension".

Recommendation
Approve.
```

```
TC-P9M9-04  ·  Employee ID
Phase list item: Standard v4.1 section 5.3, Tier C (schema)
Area: staff_profiles.employee_id

What changes
An optional employee ID on each person, up to 30 characters, used
once per company. Shown on the staff page; the staff list finds it.

What could go wrong
- Two people get the same ID.
How we guard against it
- The database refuses a second one in the same company, whatever
  the capital letters. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M9-05  ·  Email required for every staff member
Phase list item: Standard v4.1 section 7.2, Tier C (login)
Area: staff form

What changes
Every staff save now needs an email, and one email belongs to one
person in HomeDesk. People saved before without an email keep
signing in with their password until someone adds one. Because the
email now signs the person in with a code, only the Owner or someone
allowed to send password links may change it, an Owner's email only
that Owner (or the HomeDesk super admin), and a change signs the
person out everywhere.

What could go wrong
- Editing an old staff member fails until an email is typed.
- Someone changes a person's email to their own and signs in as them.
How we guard against it
- The form says why. No one loses sign-in.
- The change rules above, checked in the database; a direct change
  is refused even for the Owner (DL-2892). Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M9-06  ·  Owner role only by handover
Phase list item: Standard v4.1 section 5.6, Tier C (permissions)
Area: staff form, staff guard in the database

What changes
The staff form no longer offers the Owner role. "Make Owner" on a
person's page starts an Owner handover instead.

What could go wrong
- Someone makes themselves or a friend an Owner without the checks.
How we guard against it
- The database refuses the Owner role in any direct change, even the
  Owner's own. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M9-07  ·  Owner handover with codes from both people
Phase list item: Standard v4.1 section 5.6, Tier C (permissions, irreversible step)
Area: owner_handovers, handover page

What changes
An Owner chooses "Add as another Owner" or "Hand over and step down"
(and their own role afterwards), confirms with a code from their
email; then the other person confirms with a code from their own
email. Then the change happens and every Owner is told. It ends after
24 hours if not finished; either side can cancel.

What could go wrong
- An Owner is made by mistake or by someone else.
- The company is left with no Owner.
How we guard against it
- Nothing changes until both codes are right; each code 3 tries.
  The receiver must be active, signed in before, with an email. The
  person stepping down picks a role first. Logged. Tested.

Can it be undone?
Yes, by another handover, or the super admin.

Recommendation
Approve.
```
