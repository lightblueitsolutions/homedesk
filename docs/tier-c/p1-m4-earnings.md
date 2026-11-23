# P1-M4 Tier C review cards: earnings

Cards from the earnings thread (Phase 1 step 9, section 10). Pull request: draft, built on main after money (#15) and field (#11). Decisions: DL-110 to DL-119. Changed after the independent review (reviews/p1-m4-pr22-earnings-review.md): B1 approving, rejecting and settling now lock the job first, so a payout made while the job is recalculated can no longer pay twice (card 09, two-connection checks in scripts/db-race-test.mjs); B2 a used rule keeps applying to jobs it paid and its end date cannot move before them (card 10, DL-120); S1 to S3 and N1 to N3 below.

Tests: 105 earnings database tests (file 88) and a speed test at 20,000 jobs (file 89), inside a full suite of 3,476 database tests, all passing locally; 27 earnings unit and screen tests; browser width checks run in CI.

```
TC-P1M4-08  ·  Earnings tables: rules, tiers, job shares, incentive lines
Phase list item: Phase 1, item 9 (earnings), sections 10.1 to 10.3
Area: Database, money

What changes
New tables for incentive rules (with up to 20 tiers), each team member's
share on a job (for workspaces that split by set percentages) and incentive
lines. HomeDesk works out and records incentives; it never pays them. A line
moves Pending approval -> Approved -> Settled, or to Rejected. The rule's
"department" is the workspace (assumption 3).

What could go wrong
- Someone changes a line's amount or person after the fact.
- A settled incentive is changed or deleted, so the books no longer match
  what was paid.
- A rule points at another company's workspace, branch or role.
How we guard against it
- A line's person, job, rule and amount can never change; no line can be
  deleted, even by the server key. Settled and rejected lines are frozen;
  only the allowed status moves are accepted.
- Mistakes after settling become a new correction line (+ or -).
- A rule's lists are checked against the company on every save.

Tested
Database tests for the line guard (every forbidden change), rule scope
checks, two-company separation and catalogue checks on all four tables.

Can it be undone?
Yes before real data. Afterwards tables are only added to.

Recommendation
Approve.
```

```
TC-P1M4-09  ·  How incentives are worked out
Phase list item: Phase 1, item 9 · sections 10.2 to 10.4
Area: Money, calculation

What changes
When a job is Completed, each switched-on rule that covers the job's
workspace, branch and completion day makes lines. Who earns: the job team
(assigned and accompanying staff; the company driver is not team) or the
first-entry person, only in the rule's roles. Amount: flat per job, a percent
of the job's recorded sales (invoice rows net of corrections; delivery fee
not included), or a tier reached this calendar month counting this job.
Team jobs are split equally, with the lead worker's share, or by the job's
set percentages (card 11). Pennies are shared so lines add up exactly. The
rule editor's preview uses the same calculation (a typed amount shows an
equal split for Set percentages workspaces, and says so).

What could go wrong
- A person is paid twice, or paid for a cancelled job.
- Lines of a team job add up to more or less than the rule pays.
- The preview shows one amount and the real line another.
How we guard against it
- One calculation for real lines and preview.
- When a job is cancelled, reopened, or its invoice, team or shares change,
  open lines are rejected with the reason and one line for the difference
  is added; settled lines get a correction, never an edit (DL-115).
- One recalculation per job at a time, and approving, rejecting or settling
  a line waits for it (and it for them): tested with two connections, a
  payout made at the same moment as an invoice change pays 120, not 220.

Tested
Equal, lead and percent splits, penny rounding, first-entry rules, roles,
branches, dates, paused rules, tiers by jobs and by sales, preview equals
real, corrections after team and invoice changes and after cancelling, the
real completion path through the jobs door.

Can it be undone?
The rules of the calculation can be changed in a later release; past lines
stay as recorded and are corrected by new lines.

Recommendation
Approve.
```

```
TC-P1M4-10  ·  Rules editor: used rules keep their money terms
Phase list item: Phase 1, item 9 · sections 10.2, 10.4
Area: Money, Owner settings

What changes
Only the Owner manages rules. Once a rule has made any line, its money terms
(workspaces, branches, roles, who earns, basis, amounts, tiers) are fixed;
the Owner may still rename it, pause it or set an end date. To pay
differently, pause it and make a new rule (DL-111). The end date cannot move
before a day the rule already paid for, and a rule keeps applying to jobs it
already paid, so changing it never takes back settled pay (DL-120).

What could go wrong
- An edited rule makes old lines impossible to explain.
- A non-Owner changes how much people earn.
How we guard against it
- The database refuses money-term changes to a used rule, and changes to its
  tiers, whoever asks.
- Rule saving needs "Manage incentive rules" (Owner only by default).

Tested
Used rule refused (even for the database owner), rename allowed and history
unchanged, branch manager and receptionist cannot save rules.

Can it be undone?
Yes.

Recommendation
Approve.
```

```
TC-P1M4-11  ·  Set percentages: team shares kept per job
Phase list item: Phase 1, item 9 · section 10.2 (team split)
Area: Money, job sheet

What changes
For a workspace that splits team incentives by "Set percentages", the job
sheet shows each team member's share. The dispatcher sets them before the
job is Completed; afterwards whoever may edit a completed job. They must add
up to exactly 100. Until set, the job splits equally and its lines say
"shares not set"; setting them later corrects the lines (DL-112).
The Phase 1 document names this option but not where the numbers are kept:
this is the builder's reading. Ibrahim please choose: (i) per job, as built,
or (ii) per position on the workspace (for example assigned 60%,
accompanying share 40%), closer to the document's wording. If shares are
not set before Completed, the lines are corrected when they are, so a person
may need a second approval.

What could go wrong
- Shares that do not add up to 100 overpay or underpay.
- A job is never given shares and pays equally without anyone noticing.
How we guard against it
- The database refuses shares that do not add up to 100 or name someone not
  on the team.
- Lines of such jobs say "shares not set" and the job sheet shows it.

Tested
Shares saved and refused, who may set them, lines corrected after setting.

Can it be undone?
Yes. Another place for the percentages (per workspace or per person) can
replace this later; existing lines stay and are corrected.

Recommendation
Approve, with Ibrahim's confirmation of the reading.
```

```
TC-P1M4-12  ·  Approving, rejecting and settling incentive lines
Phase list item: Phase 1, item 9 · sections 10.1, 10.3
Area: Permissions, row level security

What changes
A new line waits for approval when the earner's staff record says so, else
it is Approved. "Approve incentives" decides lines in the branches the person
sees and lines of people who chose them as approver. Note: any branch
manager of the branch can approve, not only the named approver (DL-117).
Ibrahim may want only the named approver. "Mark incentives
settled" settles approved lines (optional note). Nobody but the Owner
decides or settles their own lines. Rejecting needs a reason, and an
approver's rejection is final for that rule and job, even of a minus
correction (DL-116, DL-117). Everyone
sees their own lines on My earnings. Every change goes through the one
server-only door, like money.

What could go wrong
- Someone approves or settles their own incentive.
- A branch manager sees or approves another branch's incentives.
- One company sees another company's incentives.
How we guard against it
- Own lines refused for everyone but the Owner.
- Branch checks on every read and action; row level security tested with
  two companies.
- No earnings table can be written directly, even by the server key.

Tested
Owner, branch manager, receptionist, cashier and field staff; own lines;
a branch the approver cannot see; the chosen approver; settle only approved;
two-company reads; speed at 20,000 jobs.

Can it be undone?
Yes for the permissions. A settled line is the record of a payout and is
corrected by a new line.

Recommendation
Approve.
```
