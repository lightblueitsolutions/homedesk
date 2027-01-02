# P1-M1 Tier C review cards: login and access

Draft cards from the login thread, for the lead's P1-M1 review pack. Pull request: #5 (built on #3). Not merged.
Decisions: DL-022 to DL-030. Tests: 989 database tests (170 of them for sign-in), 38 unit tests and 84 browser and route tests, all passing.
Independent review (22 Nov 2026): 3 blockers and 5 should-fix items, all fixed (DL-030); the changes are folded into the cards below and marked "Review fix".
Since 26 December 2026 Zoho CPaaS sends the emails, not Resend (card TC-P61M36-03). The cards below stay as they were approved.

```
TC-P1M1-06  ·  How staff and the super admin sign in, and the demo account
Phase list item: Phase 1, item 3 (login)
Area: Login

What changes
Staff sign in with their username and password. If the company's sign-in
method asks for it, an email code follows; a company can also choose "email
code only". Usernames are unique across HomeDesk and can be typed in any
case. Field staff land on their phone screens, everyone else on the home
screen. The super admin signs in on a separate page and always needs an email
code. Review fix: HomeDesk checks every password itself and keeps only a
scrambled (bcrypt) copy. Supabase Auth, which runs the sessions, holds a
random password for each person that nobody knows, and a hidden sign-in
address made of random characters, never the username or staff number.
Nobody can create a sign-in through Supabase's public sign-up.
The demo account: username "demo", the Owner of Demo Healthcare. Its password
is never written in the code or anywhere in git. A setup step reads it from a
private setting at deploy time.

What could go wrong
- Someone guesses a sign-in address or finds out which usernames exist.
- Someone guesses passwords straight against Supabase Auth, around HomeDesk.
- A staff member signs in on the super admin page, or the reverse.
- The demo account is still open when a real company starts using HomeDesk.
How we guard against it
- Wrong username, wrong password, locked and disabled all give the same
  answer, and take the same time (review fix).
- Supabase Auth's own password is never used, so guessing it gets nowhere,
  and a session made there directly reads nothing (tested).
- Each page only accepts its own kind of person. A staff sign-in is refused
  on the super admin page, and a super admin is sent away from staff screens.
- The demo password lives only in a private setting. Tests use a different,
  random password made fresh on every run. The demo account must be disabled
  or its password changed before any real company goes live.

Tested
Database tests for every sign-in step. Real sign-ins through the routes for
every built-in role, both companies and the super admin.

Can it be undone?
Yes, before real companies use it. Changing how sign-in works afterwards
means everyone signs in again.

Recommendation
Approve. Matches Phase 1 sections 3.1 and 4.4 and assumption 01-22.

Try it
Open /sign-in on a phone and on a desktop. Sign in as "demo".
```

```
TC-P1M1-07  ·  Lockout after 5 wrong passwords, and blocking a guessing address
Phase list item: Phase 1, item 3
Area: Login

What changes
5 wrong passwords in a row lock the account. The Owner and the person's
branch managers are told, and only Unblock opens it again. If one internet
address makes 20 failed attempts in 15 minutes, that address is blocked for
15 minutes. Wrong usernames and wrong codes count too.

What could go wrong
- Someone gets more than 5 guesses by trying many times at once.
- A guesser uses many usernames from one place.
- One person's mistakes lock out the whole office (one shared internet
  address).
How we guard against it
- The database checks the password while it holds the person's record, so
  attempts sent at the same moment wait in line: 10 at once get exactly 5
  tries (tested through the real sign-in route). Review fix: this now also
  covers going straight to Supabase Auth, which can no longer check
  HomeDesk passwords at all.
- Wrong email codes count towards the same 5 (review fix). For a company on
  "email code only", this means anyone who knows a username can lock that
  account with 5 wrong codes, the same as 5 wrong passwords today. The
  person's managers are told and Unblock opens it again.
- Review fix: the sign-in pages also slow floods before they reach the
  database: at most 30 tries a minute from one internet address, and only a
  few password checks at the same moment, so a flood cannot slow HomeDesk
  for every company.
- The address limit counts every failure from that address, whatever the
  username. A phone network address (IPv6) counts its whole block as one.
- Review fix: on Vercel the address comes only from Vercel's own headers, so
  a visitor cannot fake it by sending a header of their own.
- 20 failures in 15 minutes is far more than an office makes by honest
  mistakes. The block ends by itself after 15 minutes.

Tested
Database tests. Route tests send 10 wrong passwords at once, lock a real account,
check that a manager of another company cannot unblock it while the person's
own manager can, and block an address after 20 failures while other
addresses still work.

Can it be undone?
Yes: the numbers are settings in the code and can be changed.

Recommendation
Approve. Matches assumptions 01-13 and 01-21.

Try it
Type a wrong password 5 times for a test user, then unblock them from the
super admin tenant page.
```

```
TC-P1M1-08  ·  Email codes, and the super admin's sign-in
Phase list item: Phase 1, items 3 and 4
Area: Login

What changes
Sign-in codes are 6 random digits. Each code works for 10 minutes and allows
5 tries. A new code can be sent after 30 seconds, up to 5 per sign-in. Codes
are stored only in a scrambled form. Emails are sent through Resend's free
plan, as you chose. Nothing is sent until you add the Resend key and the
sender address in Vercel (steps in docs/email-setup.md).

What could go wrong
- Someone reads codes from the database or guesses them.
- Someone who knows the password keeps guessing codes.
- Until the Resend key is added, nobody can get a code. That includes the
  super admin on the live site.
- The free plan has a daily limit. A company moving many staff to email
  codes could reach it.
How we guard against it
- Codes are stored scrambled. 5 tries per code, and wrong codes count against
  the guessing address and, review fix, towards the account's 5-in-a-row lock.
- Review fix: a locked super admin is unlocked by running the provisioning
  step again (docs/supabase-auth-settings.md lists the hosted settings).
- The Resend sender switches on with two settings and off with one. If a
  send is refused, the person is told and nothing breaks.

Tested
Database tests for expiry, tries, resend limits and wrong codes. The route
tests sign the super admin in with a real code through a test-only outbox.
Unit tests show the Resend sender calls nobody until the key and sender
address both exist.

Can it be undone?
Yes, easily.

Recommendation
Approve. Then add the Resend key (docs/email-setup.md).

Try it
After the key is added: sign in at /platform/sign-in and wait for the code.
```

```
TC-P1M1-09  ·  Set-up and password reset links
Phase list item: Phase 1, item 3
Area: Login

What changes
A new staff member gets a set-up link, and a forgotten password gets a reset
link. Each link works once and lasts 24 hours. A new link cancels the older
ones. The person chooses their own password; whoever made the link never sees
it. The link can be copied or sent on WhatsApp.
Only the super admin makes an Owner's link. Only the Owner makes a Branch
Manager's link. Nobody makes a link for themselves.

What could go wrong
- An old or leaked link is used again.
- Two people use the same link at the same moment, or it is cancelled while
  in use.
- A manager resets their own boss's password to take over their account.
How we guard against it
- Links are long random codes, stored only scrambled. They are refused once
  used, expired or replaced.
- Review fix: the link is used up in the same database step that stores the
  new password, so only one use can ever set a password.
- Who may make whose link is checked on the server and again in the database.

Tested
Database tests, plus route tests: a link works once and then is refused, and
a manager cannot make a link for the Owner or for themselves.

Can it be undone?
Yes, easily.

Recommendation
Approve. Matches assumption 01-14. Known gap: a reset link does not unblock a
locked account; Unblock does that.

Try it
Super admin, then Demo Healthcare, then "Create password link" next to a
staff member.
```

```
TC-P1M1-10  ·  Idle sign-out, sign out, and "Sign out of all devices"
Phase list item: Phase 1, item 3
Area: Login

What changes
After the company's idle minutes (30 unless changed), the screen warns one
minute before and then signs the person out. Using any HomeDesk tab keeps
them signed in. "Sign out of all devices" (Owner or super admin) and Disable
end every session of that person at once. Changing your own password signs
out your other devices.

What could go wrong
- A shared desk PC is left open.
- A fired employee's phone stays signed in.
- Someone keeps a session alive by switching off the warning screen.
How we guard against it
- The database itself refuses an idle or ended session, even if the screen
  was closed or tampered with.
- Sign-in cookies cannot be read by page scripts, and every action refuses
  requests from other websites.

Tested
Database tests, plus route tests: an ended session is sent to sign-in on the
very next page, and an idle one with the reason "idle".

Can it be undone?
Yes, easily.

Recommendation
Approve. Matches assumption 01-20.

Try it
Sign in, wait past the idle minutes, and watch the warning.
```

```
TC-P1M1-11  ·  Account actions and who may use them
Phase list item: Phase 1, items 3 and 5
Area: Permissions

What changes
Unblock, Disable (with a reason), Re-enable, "Sign out of all devices" and
password links, each for the right people only. Managers act only on staff
of their own branches. Only the Owner acts on a Branch Manager, a copy of
that role, or any role that can manage staff, settings or all branches
(review fix). Only the super admin acts on an Owner or a copy of the Owner
role. Nobody acts on themselves. Each action is logged with the visitor's
own internet address (review fix). Changing your own password follows the
company setting and the password rules, with no way round them, and asks for
the current password first (review fix), so someone at a desk left signed in
cannot change it.

What could go wrong
- A receptionist or driver disables a colleague.
- A manager acts on staff of another branch or another company.
- A manager resets the password of someone in a copied manager role and
  takes over their account.
How we guard against it
- The server checks each person's permission, and the database checks again,
  in one step that acts as the person's own live session: permission,
  company, branch, and the Owner and Branch Manager rule, copies included.
- A button that shows on screen is not a permission. The database is the
  final word.

Tested
Route tests try every action as Owner, Branch Manager, Receptionist, Cashier,
Verifier, Field Staff and two people from the other company. Each gets
exactly the expected answer. Database tests cover copied Branch Manager and
Owner roles and a role with All branches.

Can it be undone?
Yes, easily.

Recommendation
Approve. Matches the Phase 1 section 4.6 permission table.

Try it
Super admin, then Demo Healthcare, then the staff list.
```

```
TC-P1M1-12  ·  Each company's data stays apart, tested with real sign-ins
Phase list item: Phase 1, item 2 (route-level half of the separation test)
Area: Schema

What changes
Every privacy rule in the database now also checks that the session is still
live. A sign-in made outside HomeDesk's own sign-in pages reads nothing.
A new route test signs in for real as people of both companies. It then reads
every company table straight from the database with their sign-in, and must
find no row of the other company.

What could go wrong
- A rule leaks once real sign-in tokens are used rather than the database
  tests' simulated users.
- A session ended a moment ago still reads data.
How we guard against it
- The real-token test runs on every change, for the Owners of both companies
  and for a field staff member.
- A session that is ended, idle or waiting for its code reads nothing,
  checked in every rule.

Tested
The real-token route test finds no leak in any table. All 989 database tests
still pass with the new check.

Can it be undone?
Yes: one migration.

Recommendation
Approve.

Try it
Nothing to click: it runs on every change.
```
