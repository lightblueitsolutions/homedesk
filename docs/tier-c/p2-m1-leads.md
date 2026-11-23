# Tier C review cards: Leads and Follow-up list

Cards from Phase 2 step 3 (leads: import, My leads, All leads, call screen, outcomes, convert to First entry, Follow-up list). Decisions: DL-600 to DL-612. The plan lists "Export only" as this step's Tier C item and lead export belongs to step 11, so these cards cover what the step does change: who can see and work leads, the conversion link to First entry, and the import. Tests: 135 database tests (94_leads: rights, add, visibility, import, every call outcome, double taps, edit and assign, convert, follow-up list and items, activity log, two companies), a speed test at 20,000 leads with a 5,000-row import (95_leads_speed), 24 unit and screen tests, browser checks on every width for the five new pages, and a browser walk that adds a lead, saves a call and converts it.

```
TC-P2M1-31  ·  Leads: who sees and works which lead
Phase list item: Phase 2 section 4 (Leads & Follow-ups), items 4.1 to 4.4
Area: Permissions, database reads and one server door (no table or policy change)

What changes
New database actions behind one server door: add, edit, assign, save a
call, convert, call a follow-up item. New reads: My leads, All leads, a
lead with its calls, the Follow-up list, a follow-up item. Every action
checks the permission again in the database and writes the activity log.

What could go wrong
- A telecaller sees or calls someone else's leads.
- A manager sees leads of a branch they do not manage.
- One company sees another company's leads or calls.
- A closed or converted lead is changed afterwards.
How we guard against it
- "Work leads (own)" sees only the person's own leads; "Import and
  assign leads" sees the leads of their own branches only (the tables'
  existing row rules, plus the same check inside every action). Tested.
- Two companies, both directions, for every read and action. Tested.
- Only open leads can be edited, assigned or called (DL-605). Tested.
- A double tap on Save call saves once. Tested.

Can it be undone?
Yes. The functions can be dropped; leads and calls stay as recorded.

Recommendation
Approve.
```

```
TC-P2M1-32  ·  Convert a lead through First entry
Phase list item: Phase 2 section 4.3 ("Interested: convert now")
Area: Jobs (First entry), leads

What changes
"Interested: convert now" opens the existing First entry screen with the
lead's mobile and name filled in. After the job is saved the lead is
linked to it and marked Converted (DL-601). The First entry form gets two
optional starting values; nothing else in First entry changes.

What could go wrong
- A lead is marked converted against someone else's or an unrelated job,
  inflating conversion figures.
- The order is lost if the second step fails.
- Pending leads appear twice.
How we guard against it
- The job must be entered by the same person in the last 2 hours, not
  cancelled, not linked already, and for the same mobile (DL-602). Tested.
- If linking fails the job stays, the lead stays open, and the person is
  told so with the reason and a link to the order (DL-603). Tested in the
  browser.
- An order cancelled later does not count as a conversion in scorecards
  or the dashboard (DL-612, for step 9 to apply).
- The job goes through the normal First entry path, so the pending lead
  toggle and department confirmation behave exactly as before. A browser
  test walks the whole conversion.

Can it be undone?
Yes. A converted lead keeps its history; removing the feature leaves
jobs untouched.

Recommendation
Approve.
```

```
TC-P2M1-33  ·  Lead import (CSV and Excel, up to 5,000 rows)
Phase list item: Phase 2 section 4.5
Area: Data entry in bulk

What changes
People with "Import and assign leads" upload a CSV or Excel file, map
the columns, see a preview, and import into one of their branches,
shared round-robin among chosen people. The file is read in the browser;
the database checks every row again (mobile, pin code, text lengths).

What could go wrong
- An import overwrites another person's open lead.
- An import lands in another branch or company.
- A malicious cell runs as a formula when the problem rows file is opened.
- A large file slows the system.
How we guard against it
- A mobile with an open lead is skipped and listed, never merged (DL-608).
  Tested.
- Branch and every chosen person are checked against the importer's own
  branches and the lead permission. Tested.
- The problem rows file escapes formulas (a leading = + - @ gets a quote).
  Tested.
- The screen sends the file in parts of at most 1,000 rows and about
  0.5 MB (DL-611), so every request stays under the server's 1 MB limit;
  one file stays one batch, and a failed part shows a message instead of
  hanging. A browser test imports a 5,000-row file with a notes column
  (1.2 MB) through the app in about 4 seconds, as one batch. In the
  database alone, 5,000 rows take about 3 seconds at 20,000 existing
  leads (limit 15 s). Larger files (over 5,000 rows or 10 MB) are refused.

Can it be undone?
Partly. Each import has a batch number; the leads can be closed, not
deleted (no hard deletes).

Recommendation
Approve.
```

```
TC-P2M1-34  ·  "Already a customer" note on a lead
Phase list item: Phase 2 section 4.2
Area: Customer data shown on leads

What changes
A lead whose mobile belongs to an active customer shows "Already a
customer" and the last order date (DL-610).

What could go wrong
- A telecaller learns more about a customer than they need.
How we guard against it
- Only the fact and the last order date are shown, only to people with a
  lead permission, only within their company. Tested.

Can it be undone?
Yes, by removing the note from the read.

Recommendation
Approve.
```
