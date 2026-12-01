# Tier C review cards: Hidden onboarding and setup wizard (Phase 4 steps 4 and 5)

Cards from P4-M3 (Phase 4 sections 4 and 5; Tier C list item 4). Decisions: DL-1535 to DL-1544. Migration: 20261202800100_p4_onboarding_setup.sql. Tests: 31 database tests (99_p4_onboarding), unit tests for the form checks and wizard model, and a browser test that the hidden page refuses everyone but the Super admin. Step 9 (map usage per company) was already shown in step 2 (DL-1544).

```
TC-P4M3-01  ·  Who may onboard a company
Phase list item: Phase 4, Tier C item 4
Area: /platform/onboard, /api/platform/onboard,
      public.platform_onboard_tenant

What changes
A hidden page, in no menu, where the Super admin creates a company.

What could go wrong
- Support, an Owner or anyone signed in creates a company.
How we guard against it
- The page sends everyone but the Super admin away; the route
  refuses; the database door is server-only and checks the Super
  admin again as the caller's live session. Tested.

Can it be undone?
Not applicable (access rule).

Recommendation
Approve.
```

```
TC-P4M3-02  ·  Creating the company
Phase list item: Phase 4, Tier C item 4
Area: platform_onboard_tenant, app.create_tenant, tenant triggers

What changes
The company is created Active with the standard settings, roles,
payment modes and cancel reasons, on the chosen plan, cycle, allowed
branches, paid until and add-on. The Owner is added without a
sign-in. Logged in the platform log.

What could go wrong
- A half-made company after a bad form.
- Two companies from a double tap.
- A new company sees another's data.
How we guard against it
- Every field is checked before anything is written; a refused form
  creates nothing. Tested.
- A request key returns the same company. Tested.
- It is a normal company: the separation rules apply as for every
  company (unchanged).

Can it be undone?
Partly: the company can be suspended at once and removed after the
usual 7-day wait. Only onboard real companies on Ibrahim's say-so.

Recommendation
Approve.
```

```
TC-P4M3-03  ·  The Owner's set-up link
Phase list item: Phase 4, Tier C item 4
Area: app_auth.one_time_links (owner_setup), /link/[token]

What changes
A one-time link for the Owner (24 hours, works once) to choose a
username and password. Shown once to the Super admin with WhatsApp,
email and copy buttons.

What could go wrong
- The link is reused or works after 24 hours.
- The link is stored readable.
How we guard against it
- The existing Owner set-up link rules (P1, tested): once, 24 hours,
  only the hash stored. Tested again here for the purpose and expiry.

Can it be undone?
Yes: the Super admin makes a new link (the old one is cancelled).

Recommendation
Approve.
```

```
TC-P4M3-04  ·  Setup wizard progress
Phase list item: Phase 4, section 5
Area: public.tenant_setup, public.setup_wizard_mark, /setup

What changes
The new Owner lands in a 9-step wizard. Each step opens the screen
where it is done; progress is saved; steps 1 to 3 are needed.

What could go wrong
- Staff other than the Owner change the progress.
- Another company sees the progress.
- Existing companies are pushed into the wizard.
How we guard against it
- Owner only, server-only door. Tested.
- Read rule: own company (and Super admin, Support twin). Tested.
- Existing and seeded companies count as finished. Tested.

Can it be undone?
Yes: progress only; nothing else changes.

Recommendation
Approve.
```
