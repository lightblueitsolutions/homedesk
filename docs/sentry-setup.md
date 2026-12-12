# Error reports (Sentry)

Standard 6.1 §1.5, DL-3630. HomeDesk sends error reports to Sentry only when the DSN is set. Without it, nothing is loaded or sent.

## What the owner does (once)

1. In Sentry, open the **HomeDesk** project, then **Settings > Client Keys (DSN)**, and copy the DSN.
2. In Vercel, project `homedesk`, **Settings > Environment Variables**, add both for **Production** (and Preview only if previews should report):
   | Name                     | Value        |
   | ------------------------ | ------------ |
   | `SENTRY_DSN`             | the DSN      |
   | `NEXT_PUBLIC_SENTRY_DSN` | the same DSN |
3. Redeploy. The next error appears in Sentry within a minute.

## What is and is not sent

- Sent: the error, the page path (without anything after `?`), the browser and the release.
- Never sent: request bodies, cookies, headers, query strings, names, emails, phone numbers, console lines. Emails and phone-like numbers inside error text are replaced by `[email]` and `[number]` (src/core/monitoring/sentry-options.ts, tested in tests/unit/sentry-scrub.test.ts).
- Session replay is off and stays off.
- One request in ten is timed for speed figures; `NEXT_PUBLIC_SENTRY_TRACES_SAMPLE_RATE` (0 to 1) changes that.

Source-map upload is not set up (it needs a Sentry auth token in CI); stack traces show built file names until it is.
