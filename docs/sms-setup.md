# SMS setup

HomeDesk sends one-time codes and a few short texts by SMS (Phase 3 section 3). Until the steps below are done, nothing is sent: every message is recorded as "not sent" and its credits come back, so no company loses credits.

## 1. What Light Blue IT Solutions does once (paperwork, not code)

1. Register the business as a principal entity on an Indian DLT portal (for example Jio, Vodafone Idea or Airtel).
2. Register a 6-letter sender header (for example HMDESK).
3. Register each text as a template. Write `{#var#}` where a value goes. A code text has exactly one `{#var#}`. Malayalam needs its own registered text.
   - The rating link and tracking link texts (Phase 3 section 14) carry the link in DLT's link value type, `{#url#}`, and may have one `{#var#}` for the branch trade name (up to 30 characters). Example: `Rate your visit by {#var#}: {#url#} -HomeDesk`. Whitelist HomeDesk's domain for links on the DLT portal (DL-1553).
4. Open an account with the SMS gateway (MSG91 is the built-in choice, DL-920) and link the DLT entity and header.

## 2. Settings on the hosting platform (Vercel, Production)

| Name                   | Value                                                                                                                                                                             |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `MSG91_AUTH_KEY`       | The gateway's auth key (secret, never in git or chat)                                                                                                                             |
| `SMS_SENDER_ID`        | The 6-letter DLT header                                                                                                                                                           |
| `SMS_PROVIDER`         | Leave empty. Set `none` to stop sending without removing the key                                                                                                                  |
| `NEXT_PUBLIC_SITE_URL` | HomeDesk's own https address (for example `https://app.example.in`). Links sent by SMS start with it; until it is set, rating and tracking links are not offered by SMS (DL-1553) |

Check the gateway's current send endpoint against its documentation at setup; the adapter is in `src/modules/sms/server/gateway.ts`.

## 3. In HomeDesk (super admin)

1. Platform, SMS texts: add each registered text with its DLT template id, kind and language. Exactly as registered: a text never changes afterwards; to change it, add the new one (the old one switches off).
2. Platform, a company: Add credits with a note (for example the payment reference). 1 credit sends one SMS part: 160 plain characters (153 per part when longer), or 70 for Malayalam (67 per part).

## 4. What happens next

- Each SMS takes its credits when it is queued; a message the gateway refuses gets them back.
- When the balance reaches 20% of the last top-up, the company's Owners get one bell and push. The super admin's company list shows "low". The alert is checked when an SMS uses credits: a super admin correction that drops the balance below 20% alerts on the next SMS, not at once.
- Until `MSG91_AUTH_KEY` and `SMS_SENDER_ID` are set, staff screens are told SMS cannot be sent, so features fall back (points: branch manager approval).
- A message whose gateway answer never arrives (the server stopped mid-send) is marked failed after 15 minutes and its credits come back.
- Only Indian mobile numbers are served (the company's country code must be +91).
- SMS options (Settings, SMS credits and options, Owner): rating link by SMS and tracking link by SMS (off by default), and a code to the new number when a customer's mobile changes (on by default; skipped while SMS cannot be sent). "Needs customer code" for cancelling is chosen under Company settings, Cancellation control (DL-1550 to DL-1556).
- At zero nothing is sent; staff see "SMS credits finished; use WhatsApp." Each feature falls back as its section says.
