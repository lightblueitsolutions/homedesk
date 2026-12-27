# Pre-pilot checklist

What must be true before real customer data goes into HomeDesk. Last verified: 25 Dec 2026, from the 25 Dec 2026 audit (docs/progress.md has the step-by-step build status). No real customer data goes into any company until this list is closed (audit REL-01).

## Before real customer data

Safety items are tracked in the project's private audit report, not here, because this repository is public. Ibrahim is told when the last one is closed; until then no company enters real customer data.

| Item                                                                         | Audit                | State            |
| ---------------------------------------------------------------------------- | -------------------- | ---------------- |
| Security, backup, alert and account items                                    | private audit report | Open             |
| Parked pull requests cleared                                                 | REL-03               | Open             |
| Unbuilt features hidden                                                      | SCOPE-02             | Closed (DL-5320) |
| One approval rule                                                            | CON-01               | Closed (DL-5302) |
| Idle sign-out capped at 7 days                                               | CON-03               | Open             |
| Privacy notice and terms: builder drafts, a lawyer checks, builder publishes | SEC-04               | Open             |
| Outside security test on the result                                          | SEC-03               | Ibrahim books it |

## Temporary exceptions to a security rule

Standard 8.1 §1.10: a temporary exception has the owner's written yes, is limited to named records, stands here with a day by which it ends, and is taken out and checked before the first real company goes live. Separation between companies, permission checks on the server and the rules for secrets never have one.

| Exception                                                                                                                                                                                                                                                               | Whom it can reach                                                        | Agreed               | Ends                                                                                                                      | How it is taken out and checked                                                                                                                                                       |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------ | -------------------- | ------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| DL-3125: the second step of a sign-in is left out when email is the only way to give it and the email cannot be sent, or the person has no email address. Without it that person could not sign in. Every time is in the company's activity log ("two-factor skipped"). | Only people of a role whose two-step sign-in names the email code alone. | Ibrahim, 12 Dec 2026 | When a sign-in code has arrived by the new email service, and at the latest on 31 Jan 2027, before the first real company | The rule is removed: such a person is told to ask an admin. The database tests for DL-3125 are turned round, and the activity log is read to be sure that nobody still depends on it. |

A new exception gets its row here in the same change that makes it.

## Before the first paying client

| Item                                                                                         | Audit             | State                       |
| -------------------------------------------------------------------------------------------- | ----------------- | --------------------------- |
| Missing Phase 2 parts: reports with downloads, recurring orders, the rest incl. leaderboards | SCOPE-01, DL-5304 | Not started (after repairs) |
| Acceptance runs for Phases 2 and 3, Phase 1 re-run, written sign-off                         | GOV-01            | Open                        |
| Plan prices, SMS price, free period for the first client                                     | BIZ-01            | Waiting for Ibrahim         |
| Map provider for business use: prices brought to Ibrahim first                               | DEP-01            | Waiting for Ibrahim         |
| Point-in-time recovery                                                                       | DATA-01           | At the first paying client  |

## Before the first company removal (Phase 4 review, 28 Nov 2026)

- **Company download.** Done in a new way (DL-6400): zips with their own row and photo counts, never given out incomplete. Before a real company is removed, its Super Admin opens every zip once and compares the counts file with the lists.
- **Outside security review.** One more point to check at company removal is in the private audit report.
