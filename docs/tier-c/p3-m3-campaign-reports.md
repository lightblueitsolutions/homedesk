# Tier C review card: Campaign results and reports 17, 18, 28 (Phase 3 step 8)

Phase 3 step 8 (P3-M3; reports 17, 18 and 28 of Phase 2 section 11.2). The plan marks this step "not Tier C": reports only read, and there is no new permission key and no money write. The pull request still changes the database folder, which the merge gate always treats as Tier C, so this one card carries it. Decisions: DL-1490 to DL-1497. Tests: 120 database tests (99_campaign_reports) plus a speed file at 20,000 jobs (99_campaign_reports_speed, every report under 60 ms), 27 unit and screen tests.

```
TC-P3M3-141  ·  Points, offer and campaign reports
Phase list item: Phase 3 step 8, not on the Tier C list; card needed only because supabase/ changes
Area: Read-only database functions and one logged download check

What changes
Three read functions (points, offer usage, campaign results) that give
totals only, and one server-only check for downloads that writes the
activity log entry. Five indexes are added. No table or column is
added or changed, and no permission key is added: the reports use the
existing "View reports" and "Export data" keys.

What could go wrong
- A person without "View reports" reads the figures.
- A person sees branches that are not theirs.
- Another company's figures appear.
- A customer name or mobile number leaks through a report.
- A download happens without "Export data" or without a log entry.
- A typed campaign name runs as a spreadsheet formula in the CSV.
How we guard against it
- The database returns nothing without the key (tested for the Owner,
  a branch manager, a viewer, a receptionist and field staff).
- Branches come from the person's own visible branches; asking for
  another one gives nothing. Tested with a centre-only viewer.
- Every read filters by the signed-in person's company; tested with
  two companies, including empty and filled states.
- Answers hold counts and totals only; tests search the answers for
  customer names, mobiles and ids.
- The download door checks "Export data" and logs first; refused
  attempts write nothing. Tested. The file text is escaped.

Can it be undone?
Yes: nothing is written except the activity log entry, which is
meant to be kept.

Recommendation
Approve.
```
