# Tier C review cards: Workspace board, Delivered column and light menu

Cards from the new board and left menu (Ibrahim's approved prototype, 1 Dec 2026). Decisions: DL-1950 to DL-1957. Migration: 20261204200000_p3_board_delivered_column.sql. Tests: 36 database checks (99_board_delivered), unit tests for the board rules and the menu, and the screen tests of the workspace home.

```
TC-P3M42-01  ·  The Delivered column switch
Phase list item: Phase 3 (board), schema and permissions
Area: workspaces table, public.set_workspace_delivered_column

What changes
Each workspace gets one new setting: show the Delivered column on the
board (on to begin with). Only the Owner can change it, from a switch
above the board. Off hides the column only.

What could go wrong
- Someone other than the Owner switches it.
- Switching it off is taken to remove delivered orders.
- The other company's Owner changes this company's board.
How we guard against it
- The database checks the Owner as the signed-in person; a manager,
  a receptionist and the other company's Owner are refused. Tested.
- Nothing is deleted or changed on any order; the delivered orders
  stay in lists, search and reports. Tested (both delivered orders
  still there after the switch is off).
- Every change is written to the activity log (once; no repeat row for
  the same value). Tested.

Can it be undone?
Yes, easily: switch it on again.

Recommendation
Approve.
```

```
TC-P3M42-02  ·  What the board reads
Phase list item: Phase 3 (board), tenant separation
Area: public.workspace_board, app.board_jobs

What changes
The board's read now also tells the screen: who each order is assigned
to, when its delay clock started and its limit, who is looking, and
(when the Delivered column is on) today's delivered orders. The old
parts of the answer are unchanged.

What could go wrong
- Another company's orders appear on the board.
- A person sees orders of branches that are not theirs.
- The board gets slow with many orders.
How we guard against it
- The read runs as the signed-in person, so the same row rules as
  before decide what they see; both companies are tested.
- Delivered orders are limited to today and at most 200.
- The existing speed test with 2,000 orders still runs on the same read.

Can it be undone?
Yes, easily: the previous read can be restored; nothing is stored.

Recommendation
Approve.
```

```
TC-P3M42-03  ·  The light left menu for everyone
Phase list item: Phase 3 (board), profiles
Area: staff_profiles.rail_tone

What changes
The new left menu is light. New people start on light, and everyone who
was on the dark menu is moved to light once. Anyone can turn "Light left
menu" off again on My profile.

What could go wrong
- Someone who chose the dark menu on purpose finds it changed.
How we guard against it
- It is one switch on My profile, and the dark menu still works. Only a
  display choice changes; no role, permission or status is touched.

Can it be undone?
Yes, easily: one switch per person.

Recommendation
Approve.
```
