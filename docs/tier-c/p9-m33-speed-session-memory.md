# P9-M33 Tier C review card: the gatekeeper remembers a live session for up to a minute (audit step 3)

Decision: DL-2834. Files: src/proxy.ts, src/core/auth/session-cache.ts (unit tested).

```
TC-P9M33-01  ·  Lighter session check on in-app clicks
Area: Login

What changes
Before every request the gatekeeper asked the database whether the
session is still live. Now, for clicks inside the app, page prefetches
and the screens' background reads, a "live" answer is remembered for up
to one minute per session. Full page loads (typing an address, reload),
every save, every answer other than "live", the pages of switchable
modules (Leads, Dashboard, Appointments, Loyalty pages), any company that
is not active and the Owner's download-only session are always checked
afresh. A remembered answer also ends at the moment the session would
turn idle, so the idle sign-out time is unchanged.

The catch (for Ibrahim to accept on his card)
After "sign out everywhere", a lock, a disabled account or a paused
company, a screen that is already open can keep moving between pages for
up to one minute before it lands on the sign-in page. During that minute
every page and route still checks the session on the server and the
database refuses every row, so nothing is shown and nothing can be
saved. A full page load or a save shows the sign-in page at once, with
its reason.
One case is not backed by the database: when the platform schedules a
company for removal, its Owner (who may see everything in that company)
can keep moving between pages for up to one minute before the screen
narrows to the download page. Nobody else sees anything they could not.

What could go wrong
- A signed-out person sees data: no, the page check (my_access) and the
  database read the live session on every request.
- A switched-off module's page stays open: its pages always ask afresh
  (independent review B1, /mnt/project-files/reviews/
  speed-pr142-session-memory-review.md).
- One person's answer is used for another: the memory is keyed by the
  session id and user id from the verified sign-in token.
- A session stays live past its idle limit: the memory ends at the idle
  moment.
How we guard against it
- Unit tests for every rule above; CI browser gates for sign-out
  everywhere and idle (full page loads, still immediate).

Can it be undone?
Yes. Removing the memory restores a database check on every request.

Recommendation
Approve.
```
