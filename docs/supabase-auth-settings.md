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

| Where                                           | Setting              | Value                                                                      | Why                                                                                                                                                                     |
| ----------------------------------------------- | -------------------- | -------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Vercel, project homedesk, Environment Variables | `CRON_SECRET`        | A long random value, set for Production and Preview (never in git or chat) | The nightly job that retries deleting a removed customer's stored files refuses every call without it, so failed deletions would never be retried (DL-053, TC-P1M2-11). |
| Supabase, Project Settings, Data API            | Exposed schemas      | `public` only (plus `graphql_public` if Supabase adds it)                  | The `app` and `app_auth` schemas hold internal helpers and sign-in data and must never be reachable through the web API.                                                |
| Supabase, Storage                               | Bucket `attachments` | Private (created by the migrations)                                        | Customer photos open only through a 10-minute signed link.                                                                                                              |

## Email (standard 6.1 §11.6)

| Where in the dashboard                | Setting                       | Value                                                                                                      | Why                                                               |
| ------------------------------------- | ----------------------------- | ---------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- |
| Authentication, Hooks                 | Send Email hook               | On, HTTPS, `https://www.homedesk.in/api/auth/send-email`; its secret in Vercel as `SEND_EMAIL_HOOK_SECRET` | All mail leaves through HomeDesk's one sender and one Resend key. |
| Authentication, Emails, SMTP Settings | Custom SMTP                   | Off                                                                                                        | No Resend key is kept in Supabase.                                |
| Authentication, Rate Limits           | Rate limit for sending emails | Raised to fit real traffic                                                                                 | The default is very low.                                          |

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

## Vercel firewall rate limit (before the pilot)

Each password check costs about 45 ms of database CPU on purpose. The app already holds each visitor address to 30 sign-in requests a minute and each server instance to 4 password checks at once (`src/core/auth/throttle.ts`). Those limits live in each instance's memory, so add a platform-wide rule as well:

- Vercel project `homedesk`, Firewall, add a rule: path starts with `/api/auth/` or equals `/api/me/password`, method POST, rate limit 30 requests per 60 seconds per IP, action: deny (429).
