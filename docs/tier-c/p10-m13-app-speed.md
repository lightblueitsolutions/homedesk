# Tier C review card: fonts, images, quiet waits and a page-weight check (standard 6.1 §13.3 A21, A25-A27, B10, B11)

Decisions: DL-3620, DL-3622 to DL-3624. Tier C only because it touches CI (.github, scripts) and one line in the cash hand-over screen (src/modules/money). Tests: type check, lint, unit tests, production build, the new page-weight check.

```
TC-P10M13-03  ·  Lighter pages and a page-weight check in CI
Standard: 6.1 §13.3 A21, A25, A26, A27, B10, B11
Area: fonts (next/font), the brand mark on three customer pages
      (next/image), three short "waiting for the customer"
      checks, new CI step "First-load JavaScript per page"

What changes
- The Inter and DM Sans fonts are loaded by Next.js's font loader, so
  they are preloaded and text no longer jumps when the font arrives.
- The brand mark on the booking, tracking and location pages is a
  Next.js picture with its size set. Private photos are not touched:
  they come by their short-lived private link and are never copied to
  the picture optimiser.
- The cash hand-over code screen and the two location-link waits no
  longer ask the server while the browser tab is hidden.
- CI measures every page's first-load JavaScript and fails if any page
  grows past 430 KB (today's heaviest is 413 KB). The standard's goal is 200 KB;
  today every page is over it, mostly because the whole English
  language file (77 KB) goes to every page (DL-3624).

What could go wrong
- A font or picture looks different.
- A cash hand-over shown in a hidden tab updates when the tab is shown
  again, not before (the person is looking at another tab anyway).
How we guard against it
- Same font files and weights; checked in the build. Picture sizes are
  set by the existing styles. Unit tests pass.

Can it be undone?
Yes: revert the pull request.

Recommendation
Approve.
```
