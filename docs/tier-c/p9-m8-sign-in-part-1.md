# Tier C review cards: Sign-in part 1 (SaaS standard v4.1 step 8, sections 1.4, 5.1, 5.4, 5.5, 7.2)

Cards from P9-M8 (standard v4.1 step 8, approved for build by Ibrahim on 10 Dec 2026, with his note that the "username taken" check runs only while adding a person or changing a username). Decisions: DL-2860 to DL-2871, DL-2892, DL-2893, DL-2895. Migration: 20261211700000_std_sign_in_part1.sql. Tests: 96 database tests (99_std_sign_in), updated sign-in, admin-screen, catalogue, separation and permission tests, and unit tests for the username rule, the code limits and the 7-day session memory.

```
TC-P9M8-01  ·  New username rule
Phase list item: Standard v4.1 section 5.1, Tier C (login)
Area: staff_profiles.username, platform sign-ins, app.username_is_valid

What changes
Usernames may now be 3 to 30 characters: lowercase letters, numbers,
dot, dash and underscore, starting and ending with a letter or
number. Still one name per person across all of HomeDesk.

What could go wrong
- An existing username breaks the new rule and the person is stuck.
How we guard against it
- Every existing name was checked first; the change stops if any
  breaks the rule. None did, on the sandbox or in tests. Tested.

Can it be undone?
Yes: the rule can be narrowed again by a later change.

Recommendation
Approve.
```

```
TC-P9M8-02  ·  Live "is this username free?" check
Phase list item: Standard v4.1 section 5.1, Tier C (login)
Area: access_username_check, staff form

What changes
While adding a person, or when the Owner changes a username, the
form says "Available" or "Taken" as you type. Nowhere else.

What could go wrong
- Someone uses the check to find out which usernames exist.
How we guard against it
- Only people allowed to manage staff can use it, only the Owner
  for a changed name, and at most 60 checks a minute from one
  connection. It never says who holds a name. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M8-03  ·  Usernames freed 12 months after deactivation
Phase list item: Standard v4.1 section 5.1, Tier C (login, irreversible step)
Area: staff_profiles.released_username, daily job

What changes
12 months after a person is deactivated, a daily job frees their
username so a new person can use it. The old name stays on the
record and in the activity log. If the person comes back, the Owner
gives them a new username.

What could go wrong
- A name is freed too early, or someone signs in as the old person.
How we guard against it
- Only people deactivated more than 12 months ago are touched, once.
  A freed person cannot be re-activated without a new name. Tested.

Can it be undone?
Partly: the freed name cannot be given back automatically once
someone else takes it. The old name is always in the history.

Recommendation
Approve.
```

```
TC-P9M8-04  ·  Sign in with username, email or mobile number
Phase list item: Standard v4.1 section 5.4, Tier C (login)
Area: sign-in identity lookup

What changes
The sign-in box takes a username, an email or a mobile number. A
number without a country code uses each company's own code; no
country is assumed. Emails become unique across HomeDesk.

What could go wrong
- One number or email opens the wrong person's account.
How we guard against it
- An email belongs to one person only (the database refuses a
  second). A mobile number works only when it matches exactly one
  person; otherwise nothing matches. The password or code is still
  needed. Tested, with two companies.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M8-05  ·  Email code sign-in for everyone with an email
Phase list item: Standard v4.1 sections 5.4 and 7.1, Tier C (login)
Area: email code sign-in, invited people

What changes
Every active staff member with an email can sign in with a 6-digit
code sent to that email, in companies that use "password only" or
"email code only". A person who was added but never set up a
password can sign in this way the first time there (this replaces
needing the set-up link).
A company that chose "password + email code" keeps both checks: an
email code alone never signs anyone in there, and people there use
the set-up link and manager reset links as today (your answer on
11 Dec, DL-2895).

What could go wrong
- Someone who controls a wrong email address gets in.
- The screen reveals whether an account exists.
How we guard against it
- The code goes only to the email the company typed for that
  person. The screen looks the same for every identity, known or
  not, and for people in "password + email code" companies. A code
  sent before a company switched to "password + email code" stops
  working. Changing someone's email needs the right to send password
  links, and an Owner's email only that Owner can change; a change
  signs the person out everywhere (DL-2892). Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M8-06  ·  3 tries per code, 3 codes per 5 minutes
Phase list item: Standard v4.1 section 1.4, Tier C (login)
Area: sign-in codes

What changes
A code ends after 3 wrong tries (was 5). A person gets at most 3
codes in any 5 minutes, counted separately for codes after their
password, codes asked for by name only, and Owner handover codes;
one connection at most 10.

What could go wrong
- Someone floods a person's inbox, or guesses a code.
- A real person waits too long for a code.
How we guard against it
- The limits above, checked in the database; extra requests send
  nothing but look the same. After 5 minutes codes flow again.
- Because the counts are separate, a stranger asking for codes in
  someone's name cannot stop that person signing in with their
  password (DL-2893). Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P9M8-07  ·  Sessions end after 7 days; new companies idle 8 hours
Phase list item: Standard v4.1 section 5.5, Tier C (login)
Area: sessions, idle sign-out setting

What changes
Whatever happens, a session ends 7 days after sign-in and the
person signs in again. New companies sign people out after 8 hours
idle; existing companies keep their own setting.

What could go wrong
- People are signed out in the middle of work after 7 days.
How we guard against it
- They sign in again and carry on; nothing is lost. AI assistant
  connections keep their own limits. Tested.

Can it be undone?
Yes.

Recommendation
Approve.
```
