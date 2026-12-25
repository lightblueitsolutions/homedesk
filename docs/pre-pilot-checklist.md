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

## Before the first paying client

| Item                                                                                         | Audit             | State                       |
| -------------------------------------------------------------------------------------------- | ----------------- | --------------------------- |
| Missing Phase 2 parts: reports with downloads, recurring orders, the rest incl. leaderboards | SCOPE-01, DL-5304 | Not started (after repairs) |
| Acceptance runs for Phases 2 and 3, Phase 1 re-run, written sign-off                         | GOV-01            | Open                        |
| Plan prices, SMS price, free period for the first client                                     | BIZ-01            | Waiting for Ibrahim         |
| Map provider for business use: prices brought to Ibrahim first                               | DEP-01            | Waiting for Ibrahim         |
| Point-in-time recovery                                                                       | DATA-01           | At the first paying client  |

## Before the first company removal (Phase 4 review, 28 Nov 2026)

- **Company download completeness.** `/api/export/company` streams for at most 300 seconds (Vercel Pro, DL-5350). A company with a few hundred thousand rows could get a file that stops early (its last line is not `{"type":"end"}`), and the screen does not say so. Before any real company is removed, either confirm the file is complete (per-table row counts checked against the database), or split the download per table. A background download comes with the Phase 2 downloads (docs/backlog.md).
- **Outside security review.** One more point to check at company removal is in the private audit report.
