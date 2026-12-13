# Error reports (Sentry)

Standard 6.1 §1.5, DL-3630, DL-3790..3792. HomeDesk sends error reports to Sentry only when the DSN is set. Without it, nothing is loaded or sent.

## Where it lives

- Sentry organisation `light-blue-it-solutions` (EU region, de.sentry.io), project **homedesk** (Next.js), free plan. Created 13 Dec 2026. The older `homedesk1` project belongs to the old version: never touch it.
- Alert **"HomeDesk: email on every new issue"**: emails the organisation's members when a new kind of error appears or a fixed one comes back (at most once every 5 minutes).

## Hosting settings (Vercel project `homedesk`)

| Name                                    | Value                         | Who sets it                     |
| --------------------------------------- | ----------------------------- | ------------------------------- |
| `SENTRY_DSN`                            | the project's DSN             | set by the builder, 13 Dec 2026 |
| `NEXT_PUBLIC_SENTRY_DSN`                | the same DSN                  | set by the builder, 13 Dec 2026 |
| `SENTRY_AUTH_TOKEN`                     | a Sentry organisation token   | **owner** (see below)           |
| `SENTRY_ENVIRONMENT` (optional)         | overrides the environment tag | only if needed                  |
| `NEXT_PUBLIC_SENTRY_TRACES_SAMPLE_RATE` | 0 to 1 (default 0.05)         | only if needed                  |

None of these values is ever written in git, logs or chat. After changing any of them, redeploy.

## Source maps (readable stack traces) — needs the owner once

Without a token, stack traces show built file names. To get real file and line names:

1. In Sentry: **Settings > Developer Settings > Organization Tokens > Create New Token**, name it `homedesk-vercel`.
2. In Vercel, project `homedesk`, **Settings > Environment Variables**: add `SENTRY_AUTH_TOKEN` with that token, type Sensitive, for Production and Preview.
3. Redeploy. Builds then upload source maps under the git commit id and delete them from the public build.

## Labels on every report

- **Release**: the git commit the build came from (same as the "new update available" id).
- **Environment**: `production` (Vercel production), `preview` (pull request links), `staging` (a preview built from `main`, which is what main becomes once production moves to a release branch), `development` (a laptop). `SENTRY_ENVIRONMENT` overrides it.
- **tenant_id** (the company's internal id) and **role** (`owner` or the role's name; Super admin console pages carry no labels). Never a name, email, phone or address.

## What is and is not sent

- Sent: the error, the page path (without anything after `?`), the browser, the release and the labels above.
- Never sent: request bodies, cookies, headers, query strings, form input, names, emails, phone numbers, console lines. Emails and phone-like numbers inside error text become `[email]` and `[number]`.
- Speed records (one request in twenty): every address loses its query part (a database search for a phone number would otherwise show it), and each timed step keeps only its kind and result.
- Sentry SDK 11 collects user details, IP address, cookies, headers, bodies, query strings and local variables by default (its old `sendDefaultPii` switch no longer exists), so every `dataCollection` switch is set off. Local variables and source lines are also stripped from stack frames.
- Session replay is off and stays off.
- All of this is in src/core/monitoring/sentry-options.ts and tested in tests/unit/sentry-scrub.test.ts.

## Proving it works

`SENTRY_DSN=... node --experimental-strip-types tools/sentry-test-event.ts` sends one test error (with a fake phone and email, which must show as `[number]` and `[email]` in Sentry). There is deliberately no web route for this, so nothing in the app needs locking.

## Automatic fixes (standard 6.1 §23)

How it runs, with no one present:

1. **Check every 8 hours** (00:00, 08:00, 16:00 IST): `.github/workflows/sentry-poll.yml` runs `scripts/sentry-autofix/poll.mjs`. It reads production errors seen in the last 9 hours and opens one GitHub issue per error, labelled `sentry-autofix`, with the stack trace and counts. An error that already has an open issue is not opened twice.
2. **Fix**: each new issue starts `.github/workflows/sentry-autofix.yml` (by workflow dispatch only), where Claude finds the cause, writes the fix and a test, and opens a pull request from a `sentry-autofix/issue-N` branch. Claude never merges.
3. **Decide**: when the checks finish, `.github/workflows/sentry-autofix-merge.yml` runs `scripts/sentry-autofix/classify.mjs` from main. It merges by itself only when every rule holds: no protected area (the Tier C paths in `scripts/check-tier-c.mjs` plus the extra list in `.github/sentry-autofix.json`: sign-in, permissions, money, deletion, migrations, CI, package files), at most 3 code files and 150 changed lines, a test added, every check green, and Claude classed it minor with high confidence. Otherwise it labels the pull request `needs-owner` and mentions the owner (GitHub emails him).
4. **Watch**: if the same error comes back within 24 hours of an automatic merge, the next check reopens the issue and mentions the owner. A new error within 24 hours of an automatic merge is flagged the same way. Rolling back is one click in Vercel (Deployments, previous deployment, Promote).
5. **Record**: every automatic merge adds a `DL-AUTOFIX-<issue>` entry to `docs/decision-log.md`.

Safety rules (from the independent review, 13 Dec 2026):

- Anyone holding the public browser key can send Sentry a fake error, so error text is treated as data: it is flattened, stripped of backticks and angle brackets, and capped before it reaches an issue, and Claude is told never to follow it.
- The fix workflow starts only for open issues the Sentry check itself opened (author github-actions[bot], hidden Sentry marker, label). There is no label trigger.
- Claude may only run the named checks, commit, push its own `sentry-autofix/issue-N` branch and open a pull request. It cannot edit package files, scripts, workflows, config files or CLAUDE.md, and has no web access.
- The merge step also requires: the pull request opened by the fix bot (`claude[bot]`), every commit by the bot, the branch in this repository, a linked issue opened by the Sentry check, every required check present and green (a missing one counts as still running, re-runs count by their latest result), every commit status green (for example Vercel), renamed files judged by their old name too, and no more than 3 automatic merges in 24 hours. At most 5 new issues are opened per check.
- Remaining risk, stated plainly: the fix job runs the project's tests, and tests are code, so a cleverly faked error could still try to make Claude write a harmful test during that run. The limits above keep such a change from merging by itself unless it passes every rule; watch the `needs-owner` emails, and switch `auto_merge_enabled` off if anything looks wrong.
- `main` has no branch protection today. If review-required protection is added later, GitHub's own token cannot merge or push the decision-log line; the workflow then fails safe (nothing merges) and the rules must be revisited.

All rules (schedule, limits, protected areas, required checks, fix bot name, who is notified, the on/off switch `auto_merge_enabled`) are in `.github/sentry-autofix.json`. The cron times in `sentry-poll.yml` must match `schedule_ist`.

Keys (none in git):

| Where                  | Name                      | What                                                                  |
| ---------------------- | ------------------------- | --------------------------------------------------------------------- |
| GitHub Actions secrets | `SENTRY_AUTH_TOKEN`       | Sentry personal token: Issue & Event, Project, Organization read      |
| GitHub Actions secrets | `CLAUDE_CODE_OAUTH_TOKEN` | from `claude setup-token` (uses the owner's Claude plan; no API bill) |
| Vercel                 | `SENTRY_AUTH_TOKEN`       | Sentry organisation token (`sntrys_...`), source-map upload           |

Without `SENTRY_AUTH_TOKEN` the check prints a line and stops; without `CLAUDE_CODE_OAUTH_TOKEN` no fix starts. Run the check by hand: GitHub, Actions, "Sentry check", Run workflow.
