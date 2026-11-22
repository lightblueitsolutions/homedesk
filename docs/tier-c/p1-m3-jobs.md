# P1-M3 Tier C review cards: jobs

Draft cards from the jobs thread, for the lead's P1-M3 review pack. Pull request: draft, built on #8. Not merged.
Decisions: DL-070 to DL-074. Tests: 2,379 database tests (159 of them for jobs) and 155 unit and screen tests, all passing locally; browser width checks run in CI.

```
TC-P1M3-01  ·  Jobs tables and who can see them
Phase list item: Phase 1, item 6 (jobs)
Area: Database, row level security

What changes
New tables for jobs, trips, stage history, assignments, job details and the
recycle bin. Every row carries the company, and the database only shows a
person the jobs of their own branches (with "View queue"), or jobs they are
on themselves. Nobody can write to these tables directly: every change goes
through a checked database action. Stage history can never be changed or
deleted. Customer details are never copied onto a job.

What could go wrong
- One company sees another company's jobs.
- A field person sees jobs of other people.
- Someone edits a job's history to hide a mistake.
How we guard against it
- Row level security on every table, tested with two companies.
- Field staff see only jobs they are assigned to.
- The history table refuses every change and delete, even from the server.

Tested
147 database tests, including separation of every jobs table between two
companies and every built-in role.

Can it be undone?
Yes, before real data exists. Afterwards tables are only added to.

Recommendation
Approve.
```

```
TC-P1M3-02  ·  First entry, pending leads and confirming an order
Phase list item: Phase 1, item 6 · Ibrahim's flow (requirements 2 to 5)
Area: Jobs

What changes
Reception records a request in one form: workspace, mobile (finds the
existing customer at once), address and what is needed. If the workspace's
Pending leads switch is on, it becomes a pending lead at the top of the
workspace home, oldest first, with a live timer. Staff call the customer and
tap "Confirm order", which moves it into the first stage. Branch staff get a
"Pending lead waiting" notification. Quick Entry buttons make a job from a
mobile number alone, or with the number pending.

What could go wrong
- Duplicate customers from retyped numbers.
- A lead is forgotten.
- A job without a mobile number is completed and nobody can be called.
How we guard against it
- The mobile lookup finds the existing customer; one customer per number.
- Leads are the largest thing on the screen, numbered by priority, marked
  urgent after 10 minutes, with a banner and a count in the browser tab.
- "Mobile number pending" blocks completion until a number is added.

Tested
Database tests for every rule; screen tests for order, timers, confirm and the
new-lead alert.

Can it be undone?
Yes. Leads can be cancelled with a reason; nothing is deleted.

Recommendation
Approve.
```

```
TC-P1M3-03  ·  Daily auto-cancel of unconfirmed leads
Phase list item: Ibrahim DL-011 (requirement 6)
Area: Jobs, database schedule

What changes
Every day at the company's chosen time (default 3:00 AM, company time zone),
pending leads still not confirmed are cancelled automatically with the reason
"Not confirmed in time". The history shows it as a system action. The Owner
sets the time in Job rules, typed any way (3 AM, 03:00, 15:30).

What could go wrong
- A lead entered a minute before the time is cancelled before anyone sees it.
- The schedule stops and leads pile up.
- It runs twice and does something twice.
How we guard against it
- Only leads entered before the moment are cancelled; a lead entered later
  waits for the next day's moment. (If you want a minimum waiting time, for
  example 2 hours, say so and it can be added.)
- It checks every minute and catches up after any gap.
- Running it again finds nothing left to do.

Tested
Database tests for the time in different companies and time zones, before and
after the moment, and repeating the run.

Can it be undone?
A cancelled lead cannot be reopened; a new entry is made instead. The schedule
can be switched off at any time.

Recommendation
Approve. Needs pg_cron switched on in the Supabase project (it is a standard
Supabase extension, no cost).
```

```
TC-P1M3-04  ·  Stage moves, verification, completion and cancellation
Phase list item: Phase 1, item 6 (sections 5.2, 7.6, 7.7)
Area: Jobs

What changes
Jobs move forward through the company's own stages. Only the branch manager
or Owner moves a job back, one step at a time. Verification cannot be
skipped and needs a verification photo to approve. Completion follows the
company switch "Only the assigned field person" (DL-012) and is blocked while
the mobile is pending, proof of delivery is missing or required job details
are empty. Cancelling needs a reason; if the company requires approval, the
job waits until a manager decides.

What could go wrong
- Someone completes a job they were not assigned to.
- A job skips Verification.
- Jobs are cancelled without a reason.
How we guard against it
- Every rule is checked in the database, not only on screen.
- A gap found in review is closed: a role with no completion permission
  could complete a job; now refused and tested.

Tested
Database tests for each rule and each built-in role.

Can it be undone?
Yes. Moves are recorded in history; a wrong cancellation is redone as a new
entry.

Recommendation
Approve.
```

```
TC-P1M3-05  ·  Job photos and the recycle bin
Phase list item: Phase 1, item 6 (sections 7.8, 7.9)
Area: Jobs, storage

What changes
Staff add up to 5 photos to a job, plus verification photos and proof of
delivery. The database records each file first, then storage accepts only
that one upload, in the job's own folder (same rule as customer photos).
Deleted addresses, notes, photos and job details go to a recycle bin that the
Owner and branch managers can restore from for 90 days.

What could go wrong
- A file lands in another company's or another customer's folder.
- Deleted items are lost for good.
How we guard against it
- The folder is checked against the job, the company and the person.
- Nothing is hard-deleted; the bin keeps a record of every deletion.

Tested
Database tests for folder checks, the 5-photo limit, restore within and after
90 days, and items whose personal details were removed.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M3-06  ·  Demo jobs in the seed data
Phase list item: Seed script
Area: Seed

What changes
Two made-up demo requests for Demo Healthcare (one pending lead, one order),
numbered PD-900001 and PD-900002 so they never meet the numbers the app gives
out. Used by the browser width checks of the workspace home and job sheet.

What could go wrong
- Demo rows appear in a real company.
How we guard against it
- They are written only for the demo company's fixed id.

Tested
All database tests pass with the seed loaded.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M3-07  ·  The real internet address of every job change
Phase list item: Phase 1, item 6 · Playbook 10.4 (activity log)
Area: Jobs, activity log

What changes
Every change to a job (new entry, confirm, stage move, cancel, photos, job
details, restore, job rules) now goes through one server-only database step.
The server passes the person's live sign-in and their internet address, read
only from the hosting platform's own headers. The database acts as that
person, so every rule still applies, and the activity log records the real
address. This is the same design the login module uses.

What could go wrong
- Someone calls that step directly to act as another person.
- A visitor fakes their address with a header.
- A signed-out person keeps acting.
How we guard against it
- Signed-in users cannot call the step; only the server can, and only with
  the caller's own live sign-in.
- The address comes only from headers the platform overwrites; it is signed
  inside the database so it cannot be set any other way.
- An ended sign-in is refused.

Tested
12 database tests, written before the change: the address and the person in
the log, rules and plain reasons unchanged, Owner-only job rules, ended
sign-ins refused, users cannot call the step.

Can it be undone?
Yes.

Recommendation
Approve.
```
