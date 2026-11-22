# Email for sign-in codes (Resend)

HomeDesk emails only sign-in codes for now. Ibrahim chose Resend's free plan (DL-029). Until the two settings below exist, HomeDesk sends nothing. A company that uses an email code sees "the code could not be sent", and the super admin cannot sign in on the live site.

Never paste the key into chat, git, a document or a screenshot. It goes only into Vercel's settings.

## Steps (about 15 minutes, done by Ibrahim)

1. Create a free account at resend.com with the company's email address.
2. Add the sending domain under **Domains → Add domain**, for example `mail.<your-domain>`. Add the DNS records Resend shows at the domain's DNS provider, then wait until the domain shows **Verified**. Without a verified domain, Resend only delivers to the account owner's own address.
3. Create a key under **API Keys → Create API key**:
   - Name: `homedesk-production`
   - Permission: **Sending access**
   - Domain: the domain from step 2
   - Copy the key once. Resend never shows it again.
4. Add these in Vercel, under project **homedesk → Settings → Environment Variables**:

   | Name             | Value                                       | Environments                                                |
   | ---------------- | ------------------------------------------- | ----------------------------------------------------------- |
   | `RESEND_API_KEY` | the key from step 3 (mark it **Sensitive**) | Production (and Preview only if previews should send email) |
   | `EMAIL_FROM`     | `HomeDesk <no-reply@mail.<your-domain>>`    | the same environments                                       |

   Do not add these to the old `homedesk1` project.

5. Redeploy (Deployments → latest → Redeploy). Settings only reach a new deployment.
6. Check it: sign in on `/platform/sign-in`. The code should arrive within a minute. If it does not, look in Resend under **Emails** (it shows refusals), then check that both names are spelled exactly as above.

## Switching it off, or rotating the key

- To stop all sending without deleting the key, add `EMAIL_PROVIDER` = `none` and redeploy.
- To rotate the key, create a new one in Resend, replace `RESEND_API_KEY` in Vercel, redeploy, then delete the old key in Resend.

## Limits to watch

[Guessing] The free plan's limits were about 100 emails a day and 3,000 a month the last time we looked. Check Resend's pricing page for the current numbers. Every sign-in with a code uses one email, and so does every "send a new code". If a company switches to email codes for many staff, move to a paid plan before the daily limit is reached. A refused send fails safely: the person sees that the code could not be sent and can sign in again later.

## For developers

- Settings, in the order they win:
  - `EMAIL_PROVIDER=none` never sends.
  - `EMAIL_PROVIDER=test-outbox` writes each email to `HOMEDESK_TEST_OUTBOX_DIR`. It is for local and CI tests only, and is refused when `VERCEL_ENV=production`.
  - `EMAIL_PROVIDER=resend`, or no `EMAIL_PROVIDER` but both `RESEND_API_KEY` and `EMAIL_FROM` set, uses Resend.
  - Anything else sends nothing.
- Code: `src/core/auth/email.ts`. Tests: `tests/unit/access/email.test.ts`.
- The message body is never logged, because it holds a code.
