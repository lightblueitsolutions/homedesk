# P22-M4 Tier C review card: a limit on sign-in tries

One rule in the host's firewall, the words people see, and the note how to switch it off. No database change.

```
TC-P22M4-21  ·  At most 30 sign-in tries a minute from one internet address
Area: Sign-in

What changes
HomeDesk's host counts sign-in requests per internet address, for all its
servers together. After 30 in a minute the next ones are refused until the
minute is over. The person reads "Too many tries. Wait a minute."

What could go wrong
- A busy office with one internet address could reach the limit.
- Something that is not a sign-in could be counted.
How we guard against it
- The rule names the sign-in paths one by one. Pages, booking links and the
  every-minute run are not in it. A test fails when a sign-in path is new.
- It runs in "log only" first. One switch turns it off
  (docs/supabase-auth-settings.md).
```
