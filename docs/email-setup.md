# Email (Zoho CPaaS), standard §11.6

All HomeDesk email goes out through Zoho CPaaS (called ZeptoMail until September 2026), from HomeDesk's own domain. Ibrahim chose it on 26 December 2026 (DL-6500), and it is the only email service HomeDesk uses. The app asks Zoho to send a message, Zoho sends it from `homedesk.in`, and the receiving inbox checks the domain's DNS records to trust it. Until the first two settings below exist, HomeDesk sends nothing and treats email as not set up: ways to sign in with an email code are hidden, and a person whose only second step is an email code signs in with the password alone (DL-3125, noted in the activity log). So never remove these settings from the live site without a reason.

Never paste a key or the hook secret into chat, git, a document or a screenshot. They go only into Vercel's settings.

## The settings

All in Vercel, project **homedesk** → Settings → Environment Variables, for **Production** only. Test links hold no live keys (DL-5218). Never in the old `homedesk1` project.

| Name                     | What it is                                              | Comment to give it                              |
| ------------------------ | ------------------------------------------------------- | ----------------------------------------------- |
| `ZOHO_CPAAS_API_KEY`     | the Send Mail Token of HomeDesk's agent (**Sensitive**) | `homedesk-all-vercel-zohocpaas-apikey`          |
| `EMAIL_FROM`             | `HomeDesk - Notifications <no-reply@homedesk.in>`       | `homedesk-all-vercel-emailfrom-setting`         |
| `SEND_EMAIL_HOOK_SECRET` | the secret Supabase gives for its hook (**Sensitive**)  | `homedesk-all-vercel-supabase-emailhook-secret` |

## Setting it up

1. **Zoho.** Open [cpaas.zoho.in](https://cpaas.zoho.in) (the India site; a key from another Zoho site does not work here). Under **Domains**, `homedesk.in` must say **Verified**. If not, add the DKIM and CNAME records Zoho shows at GoDaddy, where the domain's DNS is managed. Keep a DMARC record there too: TXT, name `_dmarc`, `v=DMARC1; p=none;` at first, `p=quarantine` once the reports are clean.
2. **Account review.** Zoho reviews a new account (about 2 working days). Until then it refuses what the app sends. HomeDesk's account is past this: a live email arrived on 2 January 2027 (DL-6502).
3. **Key.** Agents → the agent with `homedesk.in` → SMTP/API → API → copy the **Send Mail Token**, and save it in Vercel as `ZOHO_CPAAS_API_KEY`. This is the only key: it is never kept in Supabase.
4. **Leave IP restriction off** for that agent. Vercel's servers have no fixed address.
5. **Supabase hook.** Authentication → Hooks → Send Email hook: on, HTTPS, `https://www.homedesk.in/api/auth/send-email`, its secret in Vercel as `SEND_EMAIL_HOOK_SECRET`.
6. **Supabase custom SMTP stays off.** Authentication → Emails → SMTP Settings.
7. **Redeploy.** Settings reach only a new deployment.

## Check after every change (§11.6 point 6)

Send each email to an outside Gmail and an outside Outlook inbox. Confirm that it arrives, is not in spam, and shows `homedesk.in` as the sender:

- a sign-in code, a two-step code, an Owner handover code, a customer location link,
- a staff alert email, once a company switches email alerts on,
- from Supabase: password reset and confirm email. HomeDesk accounts use hidden sign-in addresses, so Supabase's own emails never reach staff (the hook drops them on purpose). To check the hook end to end, send a signed test call to it for an outside address.

Seen to arrive so far: a customer location link, sent from the live site on 2 January 2027, in an inbox and not in spam (DL-6502). That inbox is at Zoho's own mail service. Not seen yet: any sign-in or two-step code, and any email to Gmail or Outlook.

## When the hook or Vercel is down (no automatic backup)

Supabase's own emails stop too. Emergency step, by hand only:

1. In Zoho, make a second agent named `homedesk-supabase-emergency` with `homedesk.in`.
2. In Supabase → Authentication → Emails → SMTP Settings, switch custom SMTP **on** with the server, port, user name and password from that agent's SMTP/API → SMTP tab, sender `no-reply@homedesk.in`.
3. Once the hook works again, switch custom SMTP **off** and delete that agent.

## Switching email off, or changing the key

- To stop all sending without deleting the key, add `EMAIL_PROVIDER` = `none` in Vercel and redeploy. Email then counts as not set up, so an email code is no longer asked for as a second step (see the top of this page).
- To change the key, generate a new token on the agent, replace `ZOHO_CPAAS_API_KEY` in Vercel, redeploy, then delete the old token in Zoho.
- To change the hook secret, generate a new one in Supabase, replace `SEND_EMAIL_HOOK_SECRET` in Vercel at once, and redeploy.

## What it costs, and when it stops

Zoho sells email in credits: one credit is 10,000 emails and lasts 6 months, and the first one is free ([Zoho's price page](https://www.zoho.com/cpaas/pricing.html), read 26 December 2026). When credits run out or expire, Zoho refuses every email, sign-in codes included. Buying credits is Ibrahim's decision. Watch the balance under **Subscription** in Zoho.

## When an email does not arrive

Vercel's log has one line per failed email: `email.send_failed`, the kind of email, and Zoho's codes. The usual ones:

| Code                         | Meaning                                           |
| ---------------------------- | ------------------------------------------------- |
| `TM_4001/SM_111`             | the sender's domain is not verified on this agent |
| `TM_4001/SM_128`             | Zoho has not reviewed the account yet             |
| `TM_4001/SERR_157`           | the key is wrong, or belongs to another Zoho site |
| `TM_3601/SERR_156`           | IP restriction is on for the agent: switch it off |
| `TM_3601/SMI_115`            | the day's limit is used up                        |
| `TM_5001/LE_102`             | no credits left                                   |
| `LE_101`                     | the credits have expired                          |
| `bad_sender` (as the status) | `EMAIL_FROM` cannot be read as "Name <address>"   |

If there is no such line, look in Zoho under the agent's email logs: the email left HomeDesk and was refused or delayed further on.

## For developers

- One sender for everything: `sendEmail` in `src/core/auth/email.ts`. No screen, route or module calls Zoho itself. Give `kind` (a short fixed word for the failure log), and `reference` when the email has a natural one.
- Settings, in the order they win: `EMAIL_PROVIDER=none` never sends; `EMAIL_PROVIDER=test-outbox` writes each email to `HOMEDESK_TEST_OUTBOX_DIR` (local and CI tests only, refused when `VERCEL_ENV=production`); otherwise Zoho, once `ZOHO_CPAAS_API_KEY` and a usable `EMAIL_FROM` are set.
- Open and click tracking are switched off in every request, because tracking rewrites links, and HomeDesk's links carry one-time codes. Keep tracking off for the agent in Zoho too.
- Supabase's emails: `src/core/auth/send-email-hook.ts` behind `/api/auth/send-email` (DL-3850).
- The address, subject and text are never logged: they can hold a code.
- Tests: `tests/unit/access/email.test.ts`, `tests/unit/access/send-email-hook.test.ts`.
