# Tier C review cards: photos, map and route on the phone, and the final checks (P22-M8, P22-M13)

No card was pressed for these: they are repairs under Ibrahim's standing rules (`docs/approvals/p22-m8-m13-repairs.md`). They stand here because they change functions of the database, tests, or files of the areas for money and access.

```
TC-P22M8-07  ·  Only a photo that really arrived counts
Area: Database (order rule)

What changes
An order is completed, and a verification approved, only when the picture is
there, whole. A photo whose sending broke off keeps its place for ten minutes
and then gives it back.
Decisions DL-6215 to DL-6217. Migrations 20270104000500 to 20270104000700.

What could go wrong
- A field person cannot complete because the picture is still on its way.
How we guard against it
- The phone sends the photo before the completion, and says what is missing.

Not touched: orders already completed, stored photos, who may do what.
```

```
TC-P22M8-08  ·  A PIN code is an area, and a long route comes in parts
Area: Database (what the map shows)

What changes
Without a map link the customer's map and the dispatch page draw the area of
the PIN code, not a pin. The route uses the words of the address. A route of
more than 4 stops comes in parts.
Decisions DL-6218 and DL-6219. Migration 20270104000800.

Not touched: a driver's pay by distance, places somebody marked.
```

```
TC-P22M13-03  ·  When no answer comes back, and for who may only look
Area: Screens of access and money

What changes
A save without an answer says so, and the same press again saves nothing
twice. A payment form keeps its amount locked until the answer comes; closed,
the page shows what was recorded. An ended sign-in leads to the sign-in page
and back. A settings page offers no button to a person who may only look; the
database refused before.
Decisions DL-6221 and DL-6223 to DL-6226. No migration.

Not touched: who may do what, sign-in rules, amounts.
```

```
TC-P22M13-04  ·  The joining date after midnight, and the final tests
Area: Database (one default), tests

What changes
A joining date that nobody typed is the day of the company, not of the server.
Every acceptance line of Phases 1 to 4 has a test that proves it.
Decision DL-6227. Migration 20270107000000.

Not touched: joining dates already stored.
```
