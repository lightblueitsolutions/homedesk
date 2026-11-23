# Tier C review card: Announcements (Phase 3 step 13)

Phase 3 step 13 (P3-M4; Phase 3 section 11). The plan marks this step "not Tier C": no money, login, permission or compliance data. The pull request still changes the database folder, which the merge gate always treats as Tier C, so this one card carries it. Decisions: DL-966 to DL-972. Tests: 83 database tests (98_announcements: who may send, what is checked, who it reaches, the bell once, scheduled release once, receipts once, taking one down, what each person may follow, two-company separation, no direct writes) and 24 unit and screen tests.

```
TC-P3M4-131  ·  Announcements
Phase list item: Phase 3 step 13 (section 11), not on the Tier C list; card needed only because supabase/ changes
Area: Database functions over two existing tables (announcements, announcement_reads)

What changes
Server-only actions to send, take down, read and acknowledge an
announcement, and read functions for what is addressed to me, what I
follow as a sender, who has read one, and who I may address. No table
or column is added or changed; two indexes are added. Bell notices go
out to the people it is addressed to; a later start releases them at
its start time.

What could go wrong
- Someone sends an announcement without the right.
- A branch manager reaches branches that are not theirs.
- Another company reads or acknowledges it.
- A person acknowledges something not addressed to them, or twice.
- The same announcement alerts people twice.
How we guard against it
- The door checks the "Send announcements" key in the database; a
  person without "See all branches" must pick branches they see.
  Tested for field staff, reception, cashier and a branch manager.
- Branches and roles of another company are refused; reads and
  receipts are by company; tested with two companies.
- Receipts are only for people it is addressed to, only while it is
  not taken down, and the first one stands (the table is append-only).
- A second tap on Send finds the first announcement; each
  announcement is released to the bell once. Tested.
- Nobody signed in can write the tables or call the door or the
  release directly. Tested.

Can it be undone?
Yes: nothing is deleted; an announcement is taken down, never removed.

Recommendation
Approve.
```
