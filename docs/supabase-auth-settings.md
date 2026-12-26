# Supabase Auth settings for the hosted project

HomeDesk does not keep `supabase/config.toml` in git. Local and CI copies are made fresh by `supabase init`. The hosted project's settings are set by hand in the Supabase dashboard. Check them before the pilot and after any change to sign-in (DL-030).

## Must be set

| Where in the dashboard                     | Setting                                                | Value                                            | Why                                                                                                                                                                                               |
| ------------------------------------------ | ------------------------------------------------------ | ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Authentication, Sign In / Providers        | Allow new users to sign up                             | Off                                              | Only HomeDesk's server creates sign-ins. With sign-ups on, anyone could create users with the public key.                                                                                         |
| Authentication, Sign In / Providers, Email | Confirm email                                          | On (default)                                     | Leaves the hidden addresses unchanged unless HomeDesk's server changes them.                                                                                                                      |
| Authentication, Rate Limits                | Token verifications, sign-ups and sign-ins per address | Raise well above the default before the pilot    | Every HomeDesk sign-in reaches Supabase Auth from Vercel's few server addresses, so the default per-address limit would stop everyone at once. HomeDesk applies its own per-visitor limits first. |
| Authentication, URL Configuration          | Site URL                                               | The real HomeDesk address                        | Not used for sign-in emails today, but keeps Supabase's own links pointing at the right site.                                                                                                     |
| Database settings                          | Statement logging                                      | Leave at the default (no statements with values) | Passwords reach the database as function arguments for hashing (DL-030).                                                                                                                          |

## Also before the pilot (customers module)

| Where                                           | Setting              | Value                                                               | Why                                                                                                                                                                     |
| ----------------------------------------------- | -------------------- | ------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Vercel, project homedesk, Environment Variables | `CRON_SECRET`        | A long random value, set for Production only (never in git or chat) | The nightly job that retries deleting a removed customer's stored files refuses every call without it, so failed deletions would never be retried (DL-053, TC-P1M2-11). |
| Supabase, Project Settings, Data API            | Exposed schemas      | `public` only (plus `graphql_public` if Supabase adds it)           | The `app` and `app_auth` schemas hold internal helpers and sign-in data and must never be reachable through the web API.                                                |
| Supabase, Storage                               | Bucket `attachments` | Private (created by the migrations)                                 | Customer photos open only through a 10-minute signed link.                                                                                                              |

## Email (standard 6.1 §11.6)

| Where in the dashboard                | Setting                       | Value                                                                                                      | Why                                                                   |
| ------------------------------------- | ----------------------------- | ---------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------- |
| Authentication, Hooks                 | Send Email hook               | On, HTTPS, `https://www.homedesk.in/api/auth/send-email`; its secret in Vercel as `SEND_EMAIL_HOOK_SECRET` | All mail leaves through HomeDesk's one sender and one Zoho CPaaS key. |
| Authentication, Emails, SMTP Settings | Custom SMTP                   | Off                                                                                                        | No email key is kept in Supabase.                                     |
| Authentication, Rate Limits           | Rate limit for sending emails | Raised to fit real traffic                                                                                 | The default is very low.                                              |

## Not needed

- Supabase Auth's own password rules: HomeDesk checks the rules itself and never uses Supabase Auth passwords.
- Supabase's email templates: Supabase Auth's emails go through the Send Email hook to `/api/auth/send-email`, which writes its own texts (docs/email-setup.md, DL-3850).
- Supabase custom SMTP: stays **off**. It is switched on only in the emergency described in docs/email-setup.md.

## Database logging must stay off (DL-030)

HomeDesk sends each password to the database once, as a function argument, so the database can hash and check it. A database log that records statements with their values would therefore record passwords. On the hosted project:

- `log_statement` stays at `none` or `ddl`, never `mod` or `all`.
- `log_min_duration_statement` stays at `-1` (off). A slow sign-in must never be logged with its values.
- `auto_explain` stays off.
- `pgaudit`, if it is ever turned on, must not log function calls with their values.

Check these in the dashboard (Database, Settings) or with `show log_statement; show log_min_duration_statement;` before the pilot and after any support ticket that changes logging. If any of them was on while people signed in, treat it as an incident (docs/incidents.md).

## Vercel firewall rate limit

Each password check costs about 45 ms of database CPU on purpose. The app already holds each visitor address to 30 sign-in requests a minute and each server instance to 4 password checks at once (`src/core/auth/throttle.ts`). Those limits live in each instance's memory, so one rule in the host's firewall is to count for all of them (TC-P22M4-21, DL-5261).

- Where: Vercel, project `homedesk`, Firewall, custom rule "Sign-in limit".
- State: not switched on yet (27 December 2026). The date goes here on the day it is.
- What it counts: POST requests to the paths in `SIGN_IN_PATHS` (`src/core/auth/sign-in-paths.ts`), together, per internet address. The console uses the same paths.
- The limit: 30 in 60 seconds, fixed window, key: IP address. Above it the answer is 429, and the screen says "Too many tries. Wait a minute."
- Not counted, on purpose: pages, booking and customer links, the every-minute run, the sign of life of an open screen (`/api/auth/heartbeat`), signing out, and Supabase's own email call (`/api/auth/send-email`), which comes from a few shared addresses.
- To switch it off: open the rule "Sign-in limit", turn it off, and publish. Touch no other rule. The limits inside the app stay on.
- A new path under `/api/auth/` must be added to the list, and to the rule, or named there as not counted: a unit test fails until it is.
