# P9-M34 Tier C review card: the security rule helpers keep their plans (audit steps 6 and 9b)

Decision: DL-2835. Migration: 20261211420000_speed_rls_helpers_plpgsql.sql. Test: 99_speed_rls_helpers.

```
TC-P9M34-01  ·  Rule helpers rewritten in plpgsql, same queries
Area: Tenant separation and permissions (speed only)

What changes
The 182 small helper functions that security rules call (which company
am I in, may I do this, which branches may I see, may I see this order)
were planned again by the database on every call, about 0.2 ms each,
hundreds of times per page. They are now written so the plan is kept.
Each keeps its exact query, copied by the migration from the live
definition, and its name, arguments, return type, security settings,
grants and comment. The jobs list read in 2 ms instead of 58 ms on the
test database, and a workspace board in about 11 ms instead of 115 ms.

What could go wrong
- A rule answers differently, so someone sees another company's or
  another branch's data, or loses access to their own.
- A helper loses its security setting or its fixed search path.
- A helper that returned the first of several rows now fails.
How we guard against it
- The queries are not retyped: the migration copies each one from the
  database. "#variable_conflict use_column" makes names mean what they
  meant in LANGUAGE sql, and "limit 1" keeps the first-row answer.
- The whole database test suite runs unchanged: two-company separation
  on every table, the permission matrix, every module's rules.
- 99_speed_rls_helpers checks every helper a rule calls was converted,
  the main helpers are still security definer with an empty search path,
  rights to run them are unchanged and the AI-session clause is kept.

Can it be undone?
Yes. A later migration can restore the LANGUAGE sql bodies (they are in
the earlier migrations).

Recommendation
Approve.
```
