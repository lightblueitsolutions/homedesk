# Tier C review card: the files of an order (P22-M10)

Decision DL-6415. No existing record is changed or removed. The change can be undone by a new migration that puts the
old function back.

```
TC-P22M10-04  ·  The files of an order show for everybody who may see the order
Area: orders, public.job_sheet and app.job_files (migration 20270106000300, DL-6415)

What changes
A role that may see the orders but not the customers can already add a
file to an order and open it. The list of files on the order page
stayed empty for it. The list now shows them. An own detail that holds
a photo then offers the photos of the order too.

What does not change
Who may open a file. Files of a complaint keep their own rule. Outside
the order the files stay closed for a role without "View customers".

What could go wrong
A company that gave a role the orders but not the customers, so that it
would not see files such as a verification photo, now sees them listed.
The role could already open them; a company that does not want this
takes the orders away from the role.

Recommendation: Approve.
```
