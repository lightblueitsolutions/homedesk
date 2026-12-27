# Tier C review card: who runs a location (P22-M13)

Decision: DL-6030. Migration: 20270106800000_left_location.sql (one check before a manager is chosen, two steps after a change of role or location). A new migration can take them out again.
Tests: 99_left_location.test.sql.

```
TC-P22M13-05  ·  Who runs a location follows the person's role and locations
Area: Permissions

What changes
- A person who gets another role is no longer manager of any location.
- A person whose location the Owner takes off their list is no longer its
  manager. The in-charge who leaves a location is no longer its in-charge.
- The database itself refuses a manager without the manager's role.

What could go wrong
- A manager is moved for a short time and moved back, or their location is
  closed and opens again: they must be chosen as manager again on the
  location's page.
How we guard against it
- The manager's entry is switched off, not deleted, and the activity log
  tells who changed what. Other managers of the location stay.

Not touched: orders, money, people who are not changed, other companies.

Recommendation: Approve
```
