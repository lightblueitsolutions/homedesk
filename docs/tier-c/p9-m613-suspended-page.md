# Tier C review card: "Subscription suspended" page from standard 6.1 §2.6

Decisions: DL-3360 to DL-3364. Migration: 20261230000700_std61_suspended_page.sql. Tests: 23 database tests (99_std61_suspended_page), unit tests for the gate rule and the page's dates, a browser test that no one else can open the page.

```
TC-P9M613-05  ·  A suspended company's people see a "Subscription suspended" page
Phase list item: Standard 6.1 §2.6, Tier C (sign-in)

What changes
- Today, when a company's subscription is suspended, its people are
  thrown back to the sign-in page with no reason given.
- Now they can sign in, and see one page: "Subscription suspended",
  since when, and how long their records are kept (90 days).
- The Super Admin also sees the subscription there: plan, billing and
  paid-until date, and how to renew. Other staff are told to ask the
  Super Admin.
- Every other page and action stays closed. The page has a Sign out
  button.
- People with two-step sign-in enter their code first, then see the page.
- Screens open at that moment move to the page by themselves, and jobs
  saved on a phone are removed there.

What could go wrong
- A suspended company's person can still sign in. They can see only
  their company's name, the dates and (Super Admin only) the plan.
How we guard against it
- The database decides who gets the page, and only for a session in
  good standing. It still reads no company records and refuses every
  save, exactly as before. Read-only, scheduled-for-removal and removed
  companies keep their current rules. Every case is tested.

Can it be undone?
Yes: one step puts back the old sign-out.

Recommendation
Approve.
```
