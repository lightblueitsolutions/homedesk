# Tier C review card: Set up Super admin button (P13-M1)

Needed to onboard the first real company, AL SHIFA MEDICAL SOLUTIONS LLP: the live project had no Super admin, so nobody could open the Onboard page. Decision: DL-4702. No migration.

```
TC-P13M1-01  ·  Set up Super admin button
Area: .github/workflows/setup-super-admin.yml, platform_admins (via scripts/provision-accounts.mjs)

What changes
A GitHub "Run workflow" button that creates or updates HomeDesk's
Super admin sign-in on the live project, using the existing account
script. The password and server key come only from GitHub secrets
that Ibrahim adds himself.

What could go wrong
- Someone else runs it and makes themselves Super admin.
- The password leaks into logs or chat.
How we guard against it
- Only the repository owner can run it (job refuses anyone else),
  and secrets cannot be read back from GitHub. The script never
  prints the password; the database keeps only a hash. Ibrahim
  deletes the password secret after the run.

Can it be undone?
Yes: delete the workflow file and the secrets; run again with a new
password to change it.

Recommendation
Approve.
```
