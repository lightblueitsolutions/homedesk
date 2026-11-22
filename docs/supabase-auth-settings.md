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

## Not needed

- Supabase Auth's own password rules: HomeDesk checks the rules itself and never uses Supabase Auth passwords.
- Supabase's email templates and SMTP: Supabase Auth never sends HomeDesk emails. Sign-in codes go through Resend (docs/email-setup.md).
