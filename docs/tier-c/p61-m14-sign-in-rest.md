# Tier C review cards: Usernames, mobile sign-in, first access (SaaS standard 6.1, sections 5.1, 5.3, 2.5)

Cards from P61-M14 (standard 6.1 step 2, thread A). Decisions: DL-3130 to DL-3134. Migration: 20261212103000_std61_sign_in_rest.sql. Tests: 18 new database tests (99_std61_sign_in_rest); the mobile tests of 99_std_sign_in now turn the company switch on first.

```
TC-P61M14-01  ·  Change my own username
Phase list item: Standard 6.1 section 5.1, Tier C (login)
Area: sign_in_action my_username, My profile

What changes
Everyone can change their own username on My profile. Same rule
and uniqueness as the staff form. Logged with old and new.

What could go wrong
- Someone forgets their new username.
How we guard against it
- Email (and mobile, where on) still sign them in; the manager
  sees the username on the staff page. Tested.

Can it be undone?
Yes: change it back.

Recommendation
Approve.
```

```
TC-P61M14-02  ·  Mobile-number sign-in is a company switch
Phase list item: Standard 6.1 section 5.3, Tier C (login)
Area: tenant_settings.is_mobile_sign_in_on, app.auth_find_staff

What changes
The Super Admin decides whether people may sign in with their
mobile number. New companies start with it off; Demo Healthcare
(and any company that exists today) keeps it on.

What could go wrong
- A company turns it off and someone who only knew their mobile
  number cannot sign in.
How we guard against it
- Username and email always work; the setting says so. Tested.
- Confirming a mobile number by SMS code first waits for the SMS
  service (your account, MSG91 and DLT).

Can it be undone?
Yes: turn the switch back on.

Recommendation
Approve.
```

```
TC-P61M14-03  ·  A Super Admin's first sign-in needs an email code
Phase list item: Standard 6.1 sections 2.5 and 5.4, Tier C (login)
Area: auth_start_session

What changes
The very first time a Super Admin signs in, an email code is
asked after the password, once email sending is set up. The
email subject now shows the code (never the word "password").

What could go wrong
- A new Super Admin with a wrong email address cannot get in.
How we guard against it
- Only once email sending is set up; until then the password is
  enough. HomeDesk support can correct the email. Tested.

Can it be undone?
Yes (code change).

Recommendation
Approve.
```
