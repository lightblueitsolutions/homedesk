# Tier C review cards: Two-step sign-in (SaaS standard 6.1, section 5.7)

Cards from P61-M13 (standard 6.1 step 2, thread A). Ibrahim's audit answer 5 (12 Dec 2026): replace the company-wide sign-in choice with full §5.7 two-factor, same model as QuDesk; existing companies keep two-factor off until they turn it on. Addition 2 (12 Dec 2026): no email codes until email sending is set up; nobody locked out. Decisions: DL-3120 to DL-3127. Migration: 20261212102000_std61_two_factor.sql. Tests: 70 new database tests (99_std61_two_factor), the email-code tests of 60_sign_in, 99_std_sign_in and 99_std61_sign_in_limits moved from the company choice to role settings, unit tests for the codes, the encryption, backup codes and remember tokens.

```
TC-P61M13-01  ·  Two-step sign-in per role and per person
Phase list item: Standard 6.1 section 5.7, Tier C (login, permissions)
Area: app_auth.role_two_factor, app_auth.staff_two_factor, role page, staff page, My profile

What changes
Each role has Off / Optional / Mandatory, which methods are
allowed (authenticator app, email code), how long a computer is
remembered (0-30 days) and whether people may turn it off
themselves. Each person can have it turned on and locked on by
whoever manages them. The company-wide sign-in choice goes away.

What could go wrong
- A Super Admin makes it Mandatory and people cannot finish
  signing in.
How we guard against it
- Mandatory with the app only: each person sets the app up on
  their next sign-in (QR code), so nobody is stuck. Email code
  only is refused until email sending is set up. Tested.

Can it be undone?
Yes: set the role back to Off.

Recommendation
Approve (your answer 5).
```

```
TC-P61M13-02  ·  Companies that used "Password + email code"
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: migration of tenant_settings.sign_in_method

What changes
A company that asked for an email code after the password gets
every role set to Mandatory with the email code, so its people
sign in exactly as before. Everyone else stays as today (off).
The old setting is kept for history; nothing reads it.

What could go wrong
- A company's sign-in changes on the day this lands.
How we guard against it
- Today only Demo Healthcare exists and it uses the password
  only (checked on the live database), so nothing changes.

Can it be undone?
Yes: roles can be set back to Off.

Recommendation
Approve.
```

```
TC-P61M13-03  ·  Authenticator app, kept encrypted
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: app_auth.totp, server encryption key

What changes
People can use an authenticator app (Google or Microsoft
Authenticator). The key is encrypted by the server before it is
stored and never shown again after set-up. Each code works once.

What could go wrong
- The server key changes and every authenticator stops working.
How we guard against it
- The key comes from TWO_FACTOR_KEY if set, else the server's
  Supabase secret key. If it ever changes, the Super Admin resets
  people and they set it up again. Written in the decision log.

Can it be undone?
Yes: a reset removes the app for a person.

Recommendation
Approve.
```

```
TC-P61M13-04  ·  The three sign-in paths, never email then email
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: auth_start_session, auth_begin_code_sign_in, auth_verify_code_sign_in

What changes
Password then app code; password then email code; email code
then app code. An email code alone never signs in someone whose
second step would be another email code: they use the password.

What could go wrong
- Someone who only had "Sign in another way" loses it.
How we guard against it
- They still sign in with their password (and the code). The
  screen answers the same as for an unknown name. Tested.

Can it be undone?
Yes (code change).

Recommendation
Approve.
```

```
TC-P61M13-05  ·  Remember this computer
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: app_auth.trusted_devices, hd_trust cookie

What changes
After the second step a person may tick a switch to skip it on
that computer for the role's days (Super Admin role: 0 by
default). Sign-out, a password change, a reset or turning
two-factor off forgets the computer.

What could go wrong
- A shared computer is remembered.
How we guard against it
- Off unless the person turns the switch on each time; the
  Super Admin chooses the days, 0 means never. Only a hash of the
  cookie is stored. Tested.

Can it be undone?
Yes: set the days to 0, or sign out.

Recommendation
Approve.
```

```
TC-P61M13-06  ·  Backup codes for Super Admins
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: app_auth.backup_codes, My profile

What changes
A Super Admin can make 10 backup codes, shown once, each usable
once, in case the phone is lost. A new set cancels the old one.

What could go wrong
- Codes are written down and found by someone else.
How we guard against it
- A backup code still needs the password first; use is logged
  with how many are left; only hashes are stored.

Can it be undone?
Yes: make a new set, or turn backup codes off on the role.

Recommendation
Approve.
```

```
TC-P61M13-07  ·  Admin reset instead of self-service reset
Phase list item: Standard 6.1 section 5.7, Tier C (login, permissions)
Area: sign_in_action reset_two_factor, platform_two_factor_reset,
      forgot-password path, access_force_password

What changes
Where two-factor applies, "Forgot password" by email code no
longer lets someone set a new password. A manager asks for a new
password instead (the person is now told by a notice). The Super
Admin resets someone's two-factor; a Super Admin who lost
everything is reset by another Super Admin or by HomeDesk support
(Product Admin) with the support request written as the reason.

What could go wrong
- A Super Admin is locked out with nobody to reset them.
How we guard against it
- Backup codes, another Super Admin, or HomeDesk support. Every
  reset is logged and the person is told. Tested.

Can it be undone?
Yes (code change).

Recommendation
Approve.
```

```
TC-P61M13-08  ·  No email codes until email sending is set up
Phase list item: Standard 6.1 section 5.7, Tier C (login)
Area: sign-in page, code-only route, role/staff saves

What changes
Until the email service key is added, the email code is not
offered anywhere: no "Sign in another way", no "Forgot password"
by code, no email method in two-factor, and Mandatory two-factor
that would rely on email alone is refused. If a role already
relies only on email, its people sign in with the password and
the log says why.

What could go wrong
- Two-factor silently does less than the Super Admin chose.
How we guard against it
- The role and staff pages say email is not set up; every skip
  is in the activity log. Adding the email key turns it on.

Can it be undone?
Yes: it switches itself on when email is set up.

Recommendation
Approve (your addition 2: nobody locked out).
```
