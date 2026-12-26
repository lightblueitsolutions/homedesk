# Tier C review card: who may see and download reports (P22-M5)

From the finish plan, milestone M5. Decisions DL-5800 to DL-5852. No stored record is changed or removed.

```
TC-P22M5-01  ·  Reports, downloads, own reports, dashboard figures
Area: reports, dashboard, money overview (migrations 20261231000000
to 20261231000800, src/modules/reports, docs/reports.md)

What changes
- The Reports page opens for "View reports" or "View money reports".
  Each person is listed only the reports they may open.
- A report shows only the person's own locations. Comparing locations
  still needs "Compare all locations".
- PDF, Excel and CSV need "Export data". Today only the Owner has it.
  Printing the daily order list stays open to the order desk.
- A download is a private link for that one person, for 24 hours. It
  stops earlier when their rights change, or when a customer in it is
  removed. Every opening is in the
  audit trail.
- Staff with a report right can make their own reports and share them
  with roles. A reader sees only their own locations and columns.
- The dashboard also shows cash held, Pay Later, leads and ratings,
  each only to people who may already see it.
- Tips no longer count inside the money received on the Money
  overview. They stand on their own line.
- Sales in the points, offers and campaign reports count completed
  orders only, as in every other report. They can be lower than today.
- Complaints in reports show only to people who handle complaints.

What could go wrong
- A file saved on a phone or computer can be passed on. HomeDesk
  cannot call it back.
- A person who signs out before a file is ready must ask again.
How we guard against it
- The database applies the limits once, for the screen and the file,
  and checks them again when the file is made and opened.
- The audit trail shows who downloaded what.

Can it be undone?
Yes. "Export data" can be switched off per role at any time.

Recommendation
Approve.
```
