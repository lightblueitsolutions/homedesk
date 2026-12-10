# P9-M30 Tier C review card: instant screens (slow-clicks audit steps 1 and 8)

Decision: DL-2830. No database change. The pull request is Tier C only because it touches files under
the sign-in and platform folders (their "force-dynamic" line is removed and a loading screen added).

```
TC-P9M30-01  ·  Loading screens and partial prefetch, sign-in and platform pages included
Area: Login pages (file paths only), every signed-in frame

What changes
Next.js's cacheComponents and partialPrefetching are switched on, as in
ShiftDesk. The 66 "force-dynamic" lines go (that setting is not allowed
with cacheComponents). Each signed-in frame (office, field, platform,
customer directory) reads who is signed in inside a Suspense boundary
behind a grey loading screen; the sign-in and customer pages also get one.

What could go wrong
- A signed-in page is cached and shown to someone else.
- A person without permission sees a screen.
- A redirect to sign-in stops happening.
How we guard against it
- Every page that reads the session or database still reads it on every
  request; the build marks them "partial prerender": only the grey loading
  screen, which has no data, is built ahead. Only /api/version (the build
  id) and pages with no data became static.
- The gatekeeper (proxy) is unchanged and still runs first on every
  request; requireStaff and requirePlatform still run in every frame, and
  every permission check in pages and the database is unchanged.
- Support is sent away from the Super admin pages (users, SMS,
  onboarding) by the gatekeeper with a real redirect; the pages check
  again. Database reads wait for a real request, never for a prefetch. In the office, a page that sends a person away
  for a missing right now does it inside the page (HTTP 200 and an
  immediate refresh), with nothing of the page sent first.
- The customer list and page check customers.view themselves too.
- CI browser gates sign in for real as each role and check separation.

Tested
next build, typecheck, lint, 937 unit tests, CI browser and database gates.

Can it be undone?
Yes. Restoring the two config lines and the force-dynamic lines.

Recommendation
Approve.
```
