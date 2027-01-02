# Pre-pilot checklist

What must be true before real customer data goes into HomeDesk. Last verified: 25 Dec 2026, from the 25 Dec 2026 audit (docs/progress.md has the step-by-step build status). No real customer data goes into any company until this list is closed (audit REL-01).

## Before real customer data

Safety items are tracked in the project's private audit report, not here, because this repository is public. Ibrahim is told when the last one is closed; until then no company enters real customer data.

| Item                                                                                  | Audit                | State            |
| ------------------------------------------------------------------------------------- | -------------------- | ---------------- |
| Security, backup, alert and account items                                             | private audit report | Open             |
| Parked pull requests cleared                                                          | REL-03               | Open             |
| Unbuilt features hidden                                                               | SCOPE-02             | Closed (DL-5320) |
| One approval rule                                                                     | CON-01               | Closed (DL-5302) |
| Idle sign-out capped at 7 days                                                        | CON-03               | Open             |
| Privacy notice and terms: builder drafts, a lawyer checks, builder publishes          | SEC-04               | Open             |
| Outside security test on the result, with the functions the server key runs (DL-5946) | SEC-03               | Ibrahim books it |

## Temporary exceptions to a security rule

Standard 8.1 §1.10: a temporary exception has the owner's written yes, is limited to named records, stands here with a day by which it ends, and is taken out and checked before the first real company goes live. Separation between companies, permission checks on the server and the rules for secrets never have one.

| Exception                                                                                                                                                                                                                                                               | Whom it can reach                                                        | Agreed               | Ends                                                                                                                      | How it is taken out and checked                                                                                                                                                       |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------ | -------------------- | ------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| DL-3125: the second step of a sign-in is left out when email is the only way to give it and the email cannot be sent, or the person has no email address. Without it that person could not sign in. Every time is in the company's activity log ("two-factor skipped"). | Only people of a role whose two-step sign-in names the email code alone. | Ibrahim, 12 Dec 2026 | When a sign-in code has arrived by the new email service, and at the latest on 31 Jan 2027, before the first real company | The rule is removed: such a person is told to ask an admin. The database tests for DL-3125 are turned round, and the activity log is read to be sure that nobody still depends on it. |

A new exception gets its row here in the same change that makes it.

## Lasting exception to the standard

Ibrahim's written choice against a rule of standard 8.1. It has no day on which it ends by itself. It is looked at again when the outside security test is done, before the first real company.

| Rule                                                                                      | What HomeDesk does instead                                                                                                                                                                                                              | Agreed                                   | What keeps it in place                                                                                                                                                                                                                                                                                                    |
| ----------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| §1.1 and §6.7: the server key is used only in background jobs, never while a person works | The server uses its key while people work, but only to run HomeDesk's own database functions. A function that acts for a person checks that person's session, company and permission itself. The key opens no table (DL-5945, DL-5946). | Ibrahim, 27 Dec 2026, on a decision card | Two tests in every run fail when the key can open a table, or when code tries to: `99_m13_server_key_tables` and `tests/unit/server-key.test.ts`. A third, `99_m13_company_walk`, gives these functions the records of another company and expects a refusal. The outside security test looks at these functions by name. |

## Three smaller differences from standard 8.1

These three are not security exceptions and have no end date. Each one stays until what stands in the last column happens (DL-5874).

| Rule                                                                      | What HomeDesk does instead                                                  | Why                                                                                  | Agreed               | Looked at again                                        |
| ------------------------------------------------------------------------- | --------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ | -------------------- | ------------------------------------------------------ |
| §8.12 to §8.14: settings lists for number series, reasons and letterheads | Order numbers run by themselves without gaps, and staff type their reasons. | No company has asked for such a list.                                                | Ibrahim, 27 Dec 2026 | When a company asks for one                            |
| §1.3: one shared checking library for everything that is typed            | Every save is checked on the server and once more in the database.          | Changing it everywhere adds risk just before the pilot and makes nothing safer.      | Ibrahim, 27 Dec 2026 | When the way of checking is changed for another reason |
| §1.4: 100 requests a minute for each internet address                     | The agreed limit is 600. The limit of 30 sign-in tries stays.               | A whole office shares one address: about 15 people with open pages would be stopped. | Ibrahim, 27 Dec 2026 | When an office of real users meets the limit           |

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
