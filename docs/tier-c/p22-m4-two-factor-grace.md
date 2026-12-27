# Tier C review pack: when a role starts to require two-step sign-in (TC-P22M4-28)

The rule is standard 8.1 §5.7, "When a role becomes Mandatory". Decision DL-5943.

## What changes for the people who use HomeDesk

- The Super Admin who makes a role Mandatory chooses when it starts: now, or in 1 to 14 days (7 at first).
- Until then everybody works on. A person who has not set it up sees a banner on every page, with the date and a "Set up now" button, and gets one alert.
- After that, an open screen asks for the second check at the next press. The person gives it once and goes on. Nobody is signed out.
- The Super Admin role becomes Mandatory together with the first other role, and stays so. A Super Admin sets up their own first; the page leads them there.
- When a Super Admin resets a person's two-step sign-in, that person is now signed out on every device.

## What could go wrong

- Somebody is stopped in the middle of their work when the period ends. The banner and the alert come first, and what is saved stays saved.
- Somebody cannot give the second check. When no method can work for a person, they are let through, as at sign-in today. A person who lost the phone is reset by a Super Admin, as today.
- Somebody with a new phone replaces the app in My profile. That now asks for a fresh sign-in, with the old app or a backup code where two-step sign-in is on. Without either, a Super Admin resets it.
- Nothing changes for a company until a Super Admin saves a role as Mandatory. Roles that are Mandatory already stay so, from the same moment as before. No saved data is rewritten.

## Proof

- `supabase/tests/database/99_m13_two_factor_grace.test.sql`: 142 tests, first that nobody is locked out, then the period, its end, "now", email only, a remembered computer, a change of role, another company, and that a browser cannot call the new door.
- `tests/unit/second-step-proxy.test.ts`: a press inside the app right after "now" reaches the code page and does not go round in circles.
- `src/modules/access/ui/two-factor-grace.test.tsx`, `src/modules/access/ui/session-list.test.tsx`, `src/core/shell/TwoFactorBanner.test.tsx`, `src/core/auth/session-cache.test.ts`.
- `tests/acceptance/two-factor-grace.spec.ts`: a Super Admin, a manager at a desk and a person with a phone, at 360, 768 and 1280 px.
- Older tests changed, with the reason in each: in `99_std61_two_factor.test.sql` the Super Admin sets up their own first, starts the role "now" and makes backup codes from a session that gave its second step; `99_speed_my_access.test.sql` leaves out the new line of the answer, as it does for two earlier ones.

## Way back

Save the role as Optional or Off: every open session is released at once.
