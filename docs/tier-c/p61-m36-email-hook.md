# Tier C review cards: Email sending and the Supabase email hook (standard 6.1 §11.6)

Cards 01 and 02 were written while Resend sent the emails, and stay as they were approved. Card 03 replaces Resend with Zoho CPaaS.

Ibrahim asked on 13 Dec 2026 for §11.6 to be followed precisely. Decisions DL-3850 to DL-3853. No database change. Tests: tests/unit/access/send-email-hook.test.ts (21) and tests/unit/access/email.test.ts (5 new).

```
TC-P61M36-01  ·  Supabase's sign-in emails go through HomeDesk's own address
Phase list item: Standard 6.1 section 11.6, Tier C (login)
Area: /api/auth/send-email, src/core/auth/send-email-hook.ts, proxy

What changes
A new address on HomeDesk receives Supabase's own emails (password
reset, confirm email, sign-in link, email change) and sends them with
HomeDesk's one email sender and the one Resend key. Supabase keeps no
email key and its own mail server stays off.

What could go wrong
- Someone outside calls the address to send emails.
- A Supabase sign-in link reaches a HomeDesk person and skips
  HomeDesk's own password and code checks.
How we guard against it
- Every call must carry Supabase's secret signature, less than 5
  minutes old; anything else is refused and nothing is sent. Tested.
- Every HomeDesk account uses a hidden address that can never get
  mail, so these emails are dropped on purpose. Tested.

Can it be undone?
Yes: switch the hook off in Supabase.

Recommendation
Approve.
```

```
TC-P61M36-02  ·  One more try, then a plain message, when an email fails
Phase list item: Standard 6.1 section 11.6, Tier C (login)
Area: src/core/auth/email.ts, sign-in error texts

What changes
When Resend does not answer or has a fault, HomeDesk tries once more.
If it still fails, the person sees "We couldn't send the email, try
again" and the server notes the failure without the address or the
code.

What could go wrong
- A sign-in code or address ends up in a log.
- The second try makes a person wait too long.
How we guard against it
- The note holds only the kind of email and Resend's answer code.
  Tested.
- A refused email is not tried again. Both tries carry the same
  one-time key, so Resend never sends the same email twice. Each try
  waits at most 5 seconds (1.5 in the Supabase hook). Tested.

Can it be undone?
Yes, by a later change.

Recommendation
Approve.
```

```
TC-P61M36-03  ·  Zoho CPaaS sends HomeDesk's emails instead of Resend
Phase list item: Standard 6.1 section 11.6, Tier C (login)
Area: src/core/auth/email.ts

What changes
Every HomeDesk email, sign-in codes included, goes out through Zoho
CPaaS in India instead of Resend. The sender's address stays
no-reply@homedesk.in. Resend is removed from the code.

What could go wrong
- Zoho refuses emails: the domain is not verified, the account is not
  reviewed yet, or the credits have run out. Then nobody gets a code.
- The Zoho key is missing on the live site. Email then counts as not
  set up, and people whose only second step is an email code sign in
  with the password alone, as decided on 12 Dec (DL-3125).
- A person gets the same code twice when Zoho answers late.
How we guard against it
- The change goes live only once the key is saved for the live site
  and the domain is verified. A real email is sent straight after.
- Zoho's reason is in the log, without the address or the code. Tested.
- Both copies hold the same code. Tested.

Can it be undone?
Yes: roll back to the version before. The Resend key stays in Vercel
until a real email has arrived through Zoho.

Recommendation
Approve.
```
