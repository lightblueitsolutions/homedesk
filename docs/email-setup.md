# Email (Resend), standard 6.1 §11.6

All HomeDesk email goes through Resend, from HomeDesk's own domain. The app asks Resend to send a message, Resend sends it from `mail.homedesk.in`, and the receiving inbox checks the domain's DNS records to trust it. Until the steps below are done, HomeDesk sends nothing: a company that uses email codes sees "We couldn't send the email, try again", and code-only sign-in and email two-step are hidden.

Never paste a key or the hook secret into chat, git, a document or a screenshot. They go only into Vercel's settings.

## What is already done (by the builder, 13 Dec 2026)

- `EMAIL_FROM` = `HomeDesk <no-reply@mail.homedesk.in>` in Vercel project **homedesk**, Production and Preview. On its own it changes nothing: sending starts only once `RESEND_API_KEY` is there too.
- The app's hook address `/api/auth/send-email` and the one sender module (see "For developers").

## Steps for Ibrahim (about 20 minutes, needs your browser sign-ins)

1. **Resend account.** One free account for Light Blue IT Solutions at resend.com (free plan only; do not buy a plan without deciding it first).
2. **Domain.** Domains → Add domain → `mail.homedesk.in`. Region: **Tokyo (ap-northeast-1)**. Resend has no India region and Tokyo is the nearest. The region cannot be changed later without deleting and re-adding the domain.
3. **DNS at GoDaddy.** `homedesk.in` is managed at GoDaddy (its name servers are domaincontrol.com), not at Vercel, so the builder cannot add these. In GoDaddy → homedesk.in → DNS, add exactly the records Resend shows:
   - the DKIM record (TXT, name like `resend._domainkey.mail`),
   - the SPF record (TXT on `send.mail`) and the MX record (on `send.mail`),
   - a DMARC record: TXT, name `_dmarc`, value `v=DMARC1; p=none;`. Move it to `p=quarantine` once a few weeks of reports are clean.
     Wait until Resend shows the domain as **Verified** before any real send.
4. **Key.** API Keys → Create API key. Name `homedesk-vercel`, permission **Sending access**, domain `mail.homedesk.in`. Copy it once. This is the only Resend key: it lives only in Vercel, never in Supabase.
5. **Vercel.** Project **homedesk** → Settings → Environment Variables → add `RESEND_API_KEY` = the key, type **Sensitive**, for **Production and Preview**. Do not add it to the old `homedesk1` project.
6. **Supabase hook.** Supabase project HomeDesk → Authentication → Hooks → Send Email hook → Add hook:
   - Type **HTTPS**, URL `https://www.homedesk.in/api/auth/send-email`
   - Press **Generate secret**, copy it, and switch the hook **on**.
   - Back in Vercel, add `SEND_EMAIL_HOOK_SECRET` = that secret (it starts `v1,whsec_`), type **Sensitive**, for Production and Preview.
7. **Supabase SMTP stays off.** Authentication → Emails → SMTP Settings: custom SMTP **off**. No Resend key is kept in Supabase.
8. **Supabase email rate limit.** Authentication → Rate Limits → "Rate limit for sending emails": raise it to fit real traffic (for example 100 per hour). HomeDesk staff never receive Supabase's own emails (see below), so this matters only if that ever changes.
9. **Redeploy** the latest production deployment so the new settings reach it, then tell the builder: the checks in "Check after every change" are run next.

## Check after every change (§11.6 point 6)

Send each email to an outside Gmail and an outside Outlook inbox and confirm it arrives, is not in spam, and shows `mail.homedesk.in` as the sender:

- a sign-in code (password plus email code, and code-only sign-in),
- a two-step code, an Owner handover code, a customer location link,
- a staff alert email (once a company switches email alerts on),
- from Supabase: password reset and confirm email. HomeDesk accounts use hidden sign-in addresses, so Supabase's own emails are never delivered to staff (the hook drops them on purpose). To check the hook end to end, the builder sends a signed test call to the hook for an outside address.

## When the hook or Vercel is down (no automatic backup)

If Vercel or the hook address is down, Supabase's own emails stop too. Emergency step, by hand only:

1. In Resend, create a new key with sending access (name `homedesk-supabase-emergency`).
2. In Supabase → Authentication → Emails → SMTP Settings, switch custom SMTP **on**: host `smtp.resend.com`, port `465`, user `resend`, password = that key, sender `no-reply@mail.homedesk.in`.
3. Once the hook works again: switch custom SMTP **off** and delete that key in Resend.

Sentry (standard §23) shows failures of the hook address, so a failure is seen quickly.

## Switching email off, or changing the key

- To stop all sending without deleting the key, add `EMAIL_PROVIDER` = `none` in Vercel and redeploy.
- To change the key: create a new one in Resend, replace `RESEND_API_KEY` in Vercel, redeploy, then delete the old key in Resend.
- To change the hook secret: generate a new one in Supabase, replace `SEND_EMAIL_HOOK_SECRET` in Vercel at once, redeploy.

## Limits to watch

[Guessing] Resend's free plan was about 100 emails a day and 3,000 a month when last checked. Every code and every "send a new code" uses one email. Check Resend's pricing page before a real company goes live; a paid plan is Ibrahim's decision.

## For developers

- One sender: `src/core/auth/email.ts` (`sendEmail`). Sign-in, two-step and handover codes, location links, staff alert emails and the Supabase hook all call it. No other code calls Resend.
- Failures: a send that got no answer, a 429 or a 5xx from Resend is tried once more; then one log line `{"event":"email.send_failed","kind":...,"status":...}` with no address, subject or text. People see "We couldn't send the email, try again". Codes never fall back to another channel.
- Supabase hook: `src/app/api/auth/send-email/route.ts` → `src/core/auth/send-email-hook.ts`. It checks the Standard Webhooks signature with `SEND_EMAIL_HOOK_SECRET` (5-minute window), builds the email (confirm, reset, magic link, email change to one or both addresses, invite, code, notices), drops mail for undeliverable addresses (all HomeDesk sign-ins use `@login.homedesk.invalid`), and sends the emails of one call together, each with two tries of at most 1.5 seconds, because Supabase waits only a few seconds. Every send carries a Resend Idempotency-Key (the same on both tries; for the hook it is built from Supabase's webhook-id), so a retry never delivers twice.
- Settings, in the order they win: `EMAIL_PROVIDER=none` never sends; `EMAIL_PROVIDER=test-outbox` writes to `HOMEDESK_TEST_OUTBOX_DIR` (tests only, refused on production); `EMAIL_PROVIDER=resend`, or both `RESEND_API_KEY` and `EMAIL_FROM` set, uses Resend.
- Tests: `tests/unit/access/email.test.ts`, `tests/unit/access/send-email-hook.test.ts`.
