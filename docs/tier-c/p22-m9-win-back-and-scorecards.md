# Tier C review card: win-back list, scorecards, leaderboard and next steps (P22-M9)

From the finish plan, milestone M9. Decisions DL-6300 to DL-6359. No stored record is changed or removed.

No card was pressed for this. It goes in on Ibrahim's standing rule of 27 December 2026: what the finish plan already
decided, and the change does not alter, needs no card (docs/approvals/p22-m9-win-back-and-scorecards.md).

```
TC-P22M9-01  ·  Win-back list, staff scorecards, leaderboard, next steps
Area: leads, scorecards, orders, reports, three settings pages
(migrations 20270105000000, 20270105000100 and 20270105000200,
src/modules/leads, src/modules/scorecards, src/modules/next-steps,
docs/win-back-and-scorecards.md, docs/next-steps.md)

What changes
- Once a day the system lists customers with no finished order for 60
  days (the Owner can change this), each once for a call. People who
  already work the follow-up calls of a location see it. The amount
  spent shows only to people who may see money.
- A customer with a "do not contact" flag is never on the list, also
  when the flag is set later. Nothing is sent to customers.
- Everyone sees their own scorecard: orders, ratings, days cash was
  overdue, sales. Staff who may not see ratings read their own average
  and driver score only for a month that is over, so nobody can work out
  which customer gave which stars. People with "View reports" see the scorecards of
  their own locations. Sales and overdue days of others also need
  "View money reports".
- The leaderboard is off. Only the Owner can switch it on. Then staff
  see the first five names at their own location, never money or
  customers. The driver score is there only for people who may see
  ratings.
- Names, numbers and places of staff are personal data.
- Two new reports: Win-back list and Staff scorecard.
- Next steps: the Owner writes what staff should suggest after an order.
  It shows to the desk of the location and to the person who did the
  order, and is answered once: done, not now, or the customer said no
  and why. After a rating it shows only to people who may see ratings.
- Nobody gets a new right. A customer with a "do not contact" flag gets
  no suggestion that calls them, writes to them or repeats by itself.

What could go wrong
- Staff may not like being compared.
- A number can be unfair: a driver with few long trips has fewer
  deliveries than one with many short ones.
How we guard against it
- Fewer than five ratings give no score and no place. People with no
  work in the period are left out. Each number says how it is made and
  opens the orders behind it.
- While the leaderboard is off the database itself answers nothing.

Can it be undone?
Yes. The leaderboard and every next step have a switch. Calls on the list can be closed.

Before you switch it on
Tell your staff before you switch the leaderboard on.
```
