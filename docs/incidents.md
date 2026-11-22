# Incidents

Every Sev1 and Sev2 goes here: date and time, what happened, who was affected, how it was found, what was done, root cause, the test added so it cannot happen again.

None yet.

## Runbook: database logs that could hold passwords

HomeDesk sends passwords to the database as function arguments for hashing (DL-030). If anyone finds `log_statement` set to `mod` or `all`, `log_min_duration_statement` set to any value other than -1, `auto_explain` turned on, or pgaudit logging function calls while people were signing in:

1. Sev2. Turn the setting back off at once (Supabase dashboard, Database, Settings).
2. Ask Supabase support to delete the logs from that period, and note the ticket here.
3. Issue reset links to everyone who signed in, set a password or changed a password during that period. The activity log lists them (`access.sign_in.succeeded`, `access.one_time_link.used`, `access.staff.password_changed`).
4. Record it here with the root cause, and add a check so it cannot happen again.
