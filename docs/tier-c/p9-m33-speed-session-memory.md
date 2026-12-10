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
every save, and every answer other than "live" are always checked
afresh. A remembered answer also ends at the moment the session would
turn idle, so the idle sign-out time is unchanged.

The catch (accepted by Ibrahim)
After "sign out everywhere", a lock, a disabled account or a paused
company, a screen that is already open can keep moving between pages for
up to one minute before it lands on the sign-in page. During that minute
every page and route still checks the person on the server and the
database refuses every row, so nothing new is shown and nothing can be
saved. A full page load or a save shows the sign-in page at once, with
its reason.

What could go wrong
- A signed-out person sees data: no, the page check (my_access) and the
  database read the live session on every request.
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
