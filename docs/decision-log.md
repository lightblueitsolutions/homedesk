# Decision log

Entries are never edited after the fact. A changed decision gets a new entry that points to the old one.

## DL-001 · 22 Nov 2026

Question: What is the product called in names, screens and documents?
Decision: HomeDesk. It is never called "version 2" anywhere. The older product on Vercel (`homedesk1`) may be called old or v1, stays live and is never touched.
Decided by: Ibrahim (project instructions and messages)
Tier: A · Affects: everything · Supersedes: none

## DL-002 · 22 Nov 2026

Question: Which git branch is production and which is staging?
Decision: `release` is production, `main` is staging, per Playbook 5.1. Supabase's GitHub link was set to production = `main`; this conflicts and is being corrected to `release`.
Decided by: Document (Playbook 2.3, 5.1)
Tier: B · Affects: Vercel, Supabase, GitHub · Supersedes: none

## DL-003 · 22 Nov 2026

Question: Package manager and framework versions?
Decision: Next.js 16 with TypeScript (strict) and npm. Assumption 1 of the Build Brief, built as assumed.
Decided by: Assumption (Build Brief 1)
Tier: B · Affects: whole app · Supersedes: none

## DL-004 · 22 Nov 2026

Question: How is the design system wired into the app?
Decision: The design system's own bundle (components, styles, tokens, fonts) is copied unchanged into `src/core/ui/ds/`, except that its last line now attaches to the global scope instead of the browser window so it also loads on the server. Every screen imports from `@/core/ui`, which wraps it once (Playbook 12.1). The untouched originals stay in `docs/design-system/`.
Decided by: Builder convention
Tier: A · Affects: all screens · Supersedes: none

## DL-005 · 22 Nov 2026

Question: The design system has no switch control. What do we do?
Decision: Built one Toggle in `src/core/ui/toggle.tsx` using the design system's tokens: a switch with the label on the left, a toggle list with "Turn all on" and "Turn all off", and a per-row table toggle with a "Select all" toggle in the header. They render as `role="switch"`.
Decided by: Document (Playbook 12.1, 12.2)
Tier: A · Affects: all screens with on/off choices · Supersedes: none

## DL-006 · 22 Nov 2026

Question: Where does the live clock show?
Decision: Desktop staff screens only (768px and wider). Phones and the whole field module have no clock. This replaces Playbook 12.3 item 1 ("on every staff screen") for phones.
Decided by: Ibrahim (message, 22 Nov 2026: clock on desktop, skip on field and mobile)
Tier: A · Affects: top bar · Supersedes: none (conflict with Playbook 12.3 resolved in his favour)

## DL-007 · 22 Nov 2026

Question: How does the "new update available" banner know a new deployment exists?
Decision: Each deployment reports its own git commit id at `/api/version`. The open page asks every 60 seconds and when the app comes back into view; if the id differs from the one it loaded with, it shows the banner with a "Refresh now" button.
Decided by: Ibrahim (requirement) and builder convention (mechanism)
Tier: A · Affects: app shell · Supersedes: none

## DL-008 · 22 Nov 2026

Question: Which widths does the sideways-scroll test cover?
Decision: Staff screens: 360, 390, 768, every 64 from 1024 to 2560, plus 1280, 1366, 1440, 1536, 1920 (Windows laptops included). Field screens: 320, 360, 375, 390, 412, 430, 768. Playbook 6.1 plus the extra widths Ibrahim asked for.
Decided by: Ibrahim (message) and Document (Playbook 6.1)
Tier: A · Affects: CI gate G11 · Supersedes: none

## DL-009 · 22 Nov 2026

Question: Security headers before login exists?
Decision: Ship no-framing, no-sniffing, strict transport, referrer and permissions headers now, plus a minimal content security policy (no framing, no plugins, same-origin forms). The full script policy with nonces is added with the login module so it can be tested against real pages.
Decided by: Builder convention (Playbook 10.4)
Tier: B · Affects: all pages · Supersedes: none

## DL-100 · 22 Nov 2026

Question: How do we stop a pull request approving itself, and a run with no tests passing?
Decision (from the Opus review of the gate design): (1) The Tier C check reads approvals from the target branch, never from the pull request, and a pull request that edits `docs/approvals/` may change nothing else; the Tier C workflow runs the check as it exists on the target branch. (2) Seed data and everything under `supabase/`, the CI workflows, the check scripts, the test and lint configuration and the width, accessibility and tick-box tests count as Tier C. (3) A unit or browser test run that finds fewer tests than expected fails (`scripts/check-tests-ran.mjs`). Database test threads must apply the same rule to their runner.
Known limit: a pull request can still edit the workflow file that runs the check, which is why `.github/` is Tier C and why `main` and `release` must require a person's review. Approval-only pull requests are the one place the check passes without card ids, so a person must review and merge them.
Decided by: Opus review thread and lead (relayed 22 Nov 2026)
Tier: C (CI gate design) · Affects: gates G4, G9, G15 · Supersedes: none
Merge review (merge thread, 22 Nov 2026): an approval line now counts only when it starts with the exact card id and the next field is "Approved", so `TC-P1M1-010 · Approved` does not approve TC-P1M1-01 and `· Not approved` approves nothing (unit test added). Further known limit: a Tier C pull request could cite an unrelated card id that is already approved; the independent review and the card-to-PR table in each pack are the guard. PR 4 itself is merged under Ibrahim's chat message cmsg_018iPxArNKZrka8CPzWioQG1MLChfDbBy4ZvVmaCf8Pnpu ("merge everything"); it had no card of its own.
