# P1-M2 Tier C review cards: settings tables

Draft cards from the settings thread (T4), for the lead's P1-M2 review pack. Payment modes are in a separate pull request by another thread and have their own card. Card ids here use numbers 11 to 13 so they do not clash with other threads' cards.
Not merged: nothing touching `supabase/` merges to main before the Supabase production-branch fix and approval.

```
TC-P1M2-11  ·  Stages, custom fields, Quick Entry buttons, message templates
Phase list item: Phase 1, item 4
Area: Schema

What changes
Each workspace gets its own list of stages, as many as the company wants. Three
always exist: New (first), Completed (the delivered stage) and Cancelled. You
can add any number of stages in between, including none. "Pending lead" is a
switch on the workspace, not a stage, so it never counts toward a minimum. Also
new: extra fields on the job sheet (up to 15 switched on per workspace), up to 3
one-tap Quick Entry buttons per workspace with the branches they show in, and
message templates per workspace with the 16 allowed placeholders. A new
workspace automatically gets default stages and five default messages.

What could go wrong
- A workspace ends up with no start or no end stage, so orders cannot flow.
- A company goes over a limit by two people adding at once.
- A message goes out with a broken placeholder like {customer nam}.
- Someone in another company changes these lists.
How we guard against it
- New, Completed and Cancelled are created and kept by the database: nobody can
  add a second one, hide one, move one or change what it means. They can be
  renamed and recoloured.
- The limits are checked inside the database with a lock, so two at once cannot
  both pass. Switching one off frees a place.
- Unknown or unclosed placeholders are refused by the database.
- Every table carries the company on each row, and the separation test tries to
  read, add, change, move and delete the other company's rows. Only "Manage
  settings" (the Owner by default) can change these lists; everyone in the
  company can read them. Nothing can be deleted: stages are hidden, the rest
  switched off. Every change is in the activity log.

Review fixes (after the independent review, DL-046)
- The name Verification is reserved, so switching Verification on always gives
  the Verification stage. Nothing of your own can come before it.
- A field cannot be required before New, Cancelled or a hidden stage.
- The Quick Entry icons are neutral (no industry icons).

Tested
56 new database tests, 13 of them for the review fixes, each failing before its
fix (limits, fixed stages, re-ordering, placeholders, permissions, other-company
attempts); the full run is 1,365 database tests, all passing. 53 screen, rule
and server-door tests; browser checks for no tick-boxes, no sideways
scroll at 30 desktop and phone widths, and accessibility on all 8 screens.

Can it be undone?
Yes, with effort: nothing is live; later migrations can change these tables.

Recommendation
Approve. Matches Phase 1 sections 5.2 to 5.4 and 5.7, and your requirement of
no minimum of three stages (DL-040). One conflict logged: the document said
"exactly one New, one Completed and one Cancelled"; we keep those three always
and allow any number between.

Try it
Settings, then Stages, Custom fields, Quick Entry, Message templates on the
preview link (sample data until the sign-in step connects the database).
```

```
TC-P1M2-12  ·  Transport options, vehicles and external drivers
Phase list item: Phase 1, item 4
Area: Schema, permissions, personal data (driver phone numbers)

What changes
The lists a company uses to say how staff reach a job: transport options (five
defaults), company vehicles with their branches, and external drivers (name,
phone, vehicle number, vehicle type typed by the company, notes, branches).
External drivers have no sign-in.

What could go wrong
- A driver's phone number is seen by someone who should not see it.
- The same vehicle is entered twice with different spacing.
- A manager changes a vehicle's availability in a branch they do not manage.
How we guard against it
- Vehicles and drivers can be read only with "Manage vehicles and external
  drivers", "Dispatch jobs" or "Manage settings", and only for branches the
  person can see. A cashier sees none. Phone numbers are hidden in the activity
  log.
- "KL 07 AB 1234" and "kl07-ab1234" count as one vehicle; a duplicate is refused.
- Branch lists can be changed only for branches the person can see. Nothing can
  be deleted; rows are switched off.
- After review: changing a vehicle or driver itself also needs the same branch
  visibility as reading it, so a manager cannot change a van or a driver's phone
  number in a branch they cannot see, even with an update that names no row.

Tested
Database tests for the above (including the no-filter update by a Branch
Manager), and separation tests against the other company on every new table.
Browser checks as in TC-P1M2-11.

Can it be undone?
Yes, with effort.

Recommendation
Approve. Matches Phase 1 sections 4.6 and 5.6 (DL-042, DL-045).

Try it
Settings, then Transport, Vehicles, External drivers.
```

```
TC-P1M2-13  ·  Default rows the database creates
Phase list item: Phase 1, item 4
Area: Schema (defaults)

What changes
When a workspace is created the database adds its default stages and five
default messages; when a company is created it adds the five default transport
options. If a company later hides a default stage, running the defaults again
never brings it back.

What could go wrong
- A default appears in a company that did not want it, or twice.
How we guard against it
- Defaults are added only for what is missing, so repeated runs add nothing
  twice. Companies can rename, switch off or hide every default except the three
  fixed stages. Only server code can run the default functions; signed-in users
  and signed-out visitors cannot.

Tested
Database tests for default stages (product delivery and service wording),
message templates and transport options; the seed runs twice without error.

Can it be undone?
Yes, easily.

Recommendation
Approve. Matches Phase 1 sections 5.2, 5.6 and 5.7 (DL-044).

Try it
Nothing extra to click.
```
