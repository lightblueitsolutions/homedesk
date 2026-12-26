# Tier C review card: dates and amounts the company's way (P17-M1)

From the full audit of 25 Dec 2026. Decision DL-5380. No stored record is changed or removed.

```
TC-P17M1-07  ·  Messages and customer pages use the company's formats
Area: message and alert texts, appointment times, customer link pages
(migration 20261227000500, DL-5380)

What changes
Dates, times, numbers and amounts in messages, alerts, appointment
times and customer pages are written the way the company chose in
Settings, or the way the branch chose when it has its own format.
Before, they always used one Indian style.

What could go wrong
- A message reads differently from the one sent last week, for a
  company whose saved format is not the old fixed style.
- A customer page asks the database for formats with its link code.
How we guard against it
- Messages already sent are not touched.
- The answer to a link code holds the country, time zone, currency
  and formats only: no name, number or order. Only the app's server
  can ask, and the booking page asks only when it is open.

Can it be undone?
Yes, by a new migration that restores the old texts.

Recommendation
Approve.
```
