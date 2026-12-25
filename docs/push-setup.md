# Push notifications on phones and computers (web push)

HomeDesk can wake a phone or computer when something needs attention, for example a pending lead waiting. Until the two keys below exist, HomeDesk sends no push at all: the bell and the on-screen alert still work, and My profile says push is not set up yet (DL-133).

Web push is free. It needs no account with any company: the site signs each push with its own key pair.

Never paste the private key into chat, git, a document or a screenshot. It goes only into Vercel's settings.

## Steps (about 10 minutes, done once)

1. On any computer with Node.js, run `npx web-push generate-vapid-keys`. It prints a **Public Key** and a **Private Key**. (The builder can do this step and hand over the public key; the private key must go straight into Vercel.)
2. Add these in Vercel, under project **homedesk → Settings → Environment Variables**:

   | Name                | Value                                                                                                                   | Environments          |
   | ------------------- | ----------------------------------------------------------------------------------------------------------------------- | --------------------- |
   | `VAPID_PUBLIC_KEY`  | the Public Key from step 1                                                                                              | Production only       |
   | `VAPID_PRIVATE_KEY` | the Private Key from step 1 (mark it **Sensitive**)                                                                     | the same environments |
   | `VAPID_SUBJECT`     | Optional: `mailto:` and a support address. Without it the site's own address (`NEXT_PUBLIC_SITE_URL`) is used (DL-5215) | the same environments |

   Do not add these to the old `homedesk1` project.

3. Redeploy (Deployments → latest → Redeploy).
4. Check it: sign in on a phone, open My profile, switch on "Push notifications on this device" and allow notifications. On iPhone, first open HomeDesk in Safari, tap Share, then Add to Home Screen, and open HomeDesk from the Home Screen.

## Switching it off, or changing the keys

- To stop all pushes without deleting the keys, add `PUSH_PROVIDER` = `none` and redeploy.
- New keys make every device's push switch stop working; each person switches it on again in My profile.

## How sending works

- A push carries no content; the device asks HomeDesk for the newest notification itself.
- Every open HomeDesk screen checks the bell every 20 seconds; after each check the server sends that company's due pushes.
- `/api/cron/push` sends due pushes for every company every minute (`vercel.json`, needs `CRON_SECRET`). If one key is missing or not valid, `/api/cron/job-health` reports it to Sentry (DL-5213).

## For developers

- `PUSH_PROVIDER=none` never sends; `PUSH_PROVIDER=test-outbox` writes each push to `HOMEDESK_TEST_OUTBOX_DIR` (local and CI only, refused when `VERCEL_ENV=production`); otherwise web push is used when both keys are set and valid.
- Code: `src/modules/messaging/server/push.ts`, page script `public/sw.js`. Tests: `src/modules/messaging/push.test.ts`, database file `85_messaging.test.sql`.
