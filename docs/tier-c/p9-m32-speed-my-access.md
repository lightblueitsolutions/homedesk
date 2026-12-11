# P9-M32 Tier C review card: "who am I" in one query (slow-clicks audit step 2)

Decision: DL-2833. Migration: 20261211410000_speed_my_access.sql. Test: 99_speed_my_access (28 checks).

```
TC-P9M32-01  ·  my_access reads a person's rights in one query
Area: Login and permissions

What changes
The check that runs on every page, bell check and board refresh ("who
is signed in and what may they do") used to ask the database 112 small
questions (each of 56 rights, twice). It now reads the person's role
grants once. Same answer, about 13 times faster (54 ms to 4 ms on the
test database). The permission rule every database rule and door uses
(permission_scope) is not changed.

What could go wrong
- A person sees a screen or menu they have no right to.
- An AI assistant's session gets more than its allow-list.
- A person from one company gets rights from another company's role.
- A locked person, an ended or idle session, or a suspended company
  still gets an answer.
How we guard against it
- A test keeps a copy of the old check and compares, for every seeded
  person (both companies, every role, branch-restricted people, platform
  users), the old and new answer key for key: normal sessions, AI
  sessions, after rewriting many grants (own, verification only, off,
  extra), with roles switched off and with no grants at all.
- Extra checks: an AI session never gets a key outside the allow-list;
  every right listed comes from the person's own role in their own
  company; no other company's branch is ever listed; nobody signed in,
  a locked person, an ended, idle or code-waiting session and a person of
  a suspended company all get nothing; read-only and scheduled-for-removal
  companies get the same answer as before. Independent review READY
  (/mnt/project-files/reviews/speed-pr141-my-access-review.md).
- Deliberately breaking the new check (dropping the AI rule, or turning
  "own" into "full") makes these tests fail.
- The database still checks every right again on every read and save.

Tested
99_speed_my_access, plus 20_permissions, 70_access_review_fixes, CI
database and browser gates.

Can it be undone?
Yes. A later migration can restore the old function body.

Recommendation
Approve.
```
