# Tier C card: failed scheduled jobs are noticed (audit findings 17 to 19)

## TC-P20M2-01 · Failure records and reports for scheduled jobs

**What changes:** when one of the 16 scheduled jobs fails, stops or goes quiet, HomeDesk writes it down and sends the job's name and an error code to Sentry, which emails the owner. Before, a failed job ended as "succeeded". Phone and desktop alerts are sent every minute instead of only while someone has HomeDesk open.

**What could go wrong:** too many alert emails. A failure that keeps happening is one alert; it is repeated to Sentry at most every 6 hours, a late job once a day. The error text can name a record, so it stays in a table no signed-in person can read, is never sent, and is removed after 30 days.

**Who can use it:** only the server. No signed-in or signed-out person can read the records or call the functions.

**Recommendation:** Approve. No company's data, money, sign-in or permission changes.
