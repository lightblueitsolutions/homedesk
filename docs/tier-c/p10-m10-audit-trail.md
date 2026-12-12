# P10-M10 Tier C review cards: audit trail (standard 6.1 section 10)

Cards for standard 6.1 section 10 (thread E). "P10" marks standard 6.1 work, not a phase; "M10" is
the section. This pull request also carries PR 155 (cards TC-P9M13-01..06, already approved by
Ibrahim's card cmsg_018iPxArNKZrka8CPzWioQG1HvegKWFVJUWKSMhZhnBYVG), merged with today's main.
Decisions: DL-3500 to DL-3506.
Migration: 20261212500000_std_audit_sign_events_chain.sql.
Tests: 34 database tests in 99_std_audit_chain; append-only, row level security and two-company
separation checks for the two new tables in 00_catalogue and 10_separation.

```
TC-P10M10-01  ·  Sign-outs and failed sign-ins go into the activity log
Standard: 6.1 section 10.1
Area: Login, activity log

What changes
Every sign-out (with its reason: pressed Sign out, idle, ended by the Owner,
password changed ...) and every failed sign-in (wrong password, wrong code,
too many codes) is now an entry in the company's activity log, about that
person. Sign-ins were already logged.

What could go wrong
- A problem writing the entry stops someone signing in or out.
- An entry lands in the wrong company.
- Someone's failed attempts are hidden.
How we guard against it
- Writing the entry can never stop the sign-in or sign-out (tested).
- The entry is written into the person's own company (tested); the log's
  reading rules are unchanged.
- Every failure that counts toward the 5-try lock writes one entry (tested).

Tested
99_std_audit_chain section 1.

Can it be undone?
Yes. Removing the three triggers stops new entries; entries already
written stay, as every log entry does.

Recommendation
Approve.
```

```
TC-P10M10-02  ·  A tamper-evident chain over the activity log
Standard: 6.1 section 10.2
Area: Database, activity log

What changes
Every activity log entry gets a fingerprint, and the fingerprints are linked
in a chain per company, kept in a separate table that can only grow. Entries
are added to the chain 15 minutes after they are written. Old entries are
chained too, without being changed. An entry in the chain can no longer be
deleted at all.

What could go wrong
- Saving becomes slower.
- The chain job loads the database.
- Old log entries get changed.
How we guard against it
- Saving does not wait for the chain: the job adds entries later.
- The job runs every 15 minutes, does nothing when there is nothing new
  (one quick look per company) and adds at most 5,000 entries a run.
- The log still refuses every change; the chain only reads it (tested).

Tested
99_std_audit_chain section 2; 00_catalogue (append-only).

Can it be undone?
Yes. Stopping the job and removing the table leaves the log as it was.

Recommendation
Approve.
```

```
TC-P10M10-03  ·  A daily check that nothing in the log was changed or removed
Standard: 6.1 section 10.2
Area: Database, activity log

What changes
Every night at 4:10 AM India time the chain is checked for every company. If
any entry was changed, removed or slipped in out of order, the check fails,
names the first bad link, and writes a "tamper check failed" entry into that
company's log. The latest result is shown to people who may read the log.

What could go wrong
- The check reports a problem that is not there.
- People see another company's result.
How we guard against it
- The check passes on an untouched chain and finds a changed entry, with
  its position (tested).
- Results are readable only inside the company, and only with the log right
  (tested; two-company separation checks).

Tested
99_std_audit_chain section 2; 10_separation.

Can it be undone?
Yes. Stopping the nightly job stops the check; results already kept stay.

Recommendation
Approve.
```
