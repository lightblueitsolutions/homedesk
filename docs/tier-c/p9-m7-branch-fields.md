# Tier C review cards: Branch word, branch ID and branch formats (SaaS standard v4.1 step 7, sections 3.2 to 3.6)

Cards from P9-M7 (standard v4.1 step 7, approved for build by Ibrahim on 10 Dec 2026). Decisions: DL-2760 to DL-2778. Migration: 20261211300000_std_branch_fields.sql. Tests: 63 database tests (99_std_branch_fields), the catalogue, separation, permission and admin-screen gates, unit tests for the word filling and the branch-else-company rule, and browser tests (branch-words.spec.ts) for the word reaching another person's open screen, the branch ID, contact email, head and own formats.

```
TC-P9M7-01  ·  New company settings: branch word, head word, branch ID format
Phase list item: Standard v4.1 sections 3.2, 3.3, 3.6, Tier C (schema)
Area: tenant_settings (branch_label_singular, branch_label_plural,
      branch_head_label, branch_code_format)

What changes
Each company chooses what it calls a branch (Location, Store, Outlet,
Branch, Site, Office, Unit or its own word, one and many) and what it
calls the person who heads one. Every screen text uses that word.
Companies that exist today keep "Branch"; a new company starts with
"Location", the standard's default. "Brand" is never allowed.

What could go wrong
- One company's word shows on another company's screens.
- A word change leaves some screens with the old word.
- When the Owner renames the word, someone else's open form is redrawn:
  text typed into a field they are not in at that moment is lost and
  must be typed again (DL-2778). The redraw waits while they are typing.
How we guard against it
- The word comes with the signed-in person's own company record;
  two-company tests pass. Tested.
- No screen text holds a fixed "branch" any more: an automatic check
  fails the build if one comes back. Other people's open screens
  change within half a minute. Tested in the browser.

Can it be undone?
Yes: the Owner changes the word back at any time.

Recommendation
Approve.
```

```
TC-P9M7-02  ·  Branch ID
Phase list item: Standard v4.1 section 3.6, Tier C (schema, irreversible step)
Area: branches.branch_code, app.next_branch_code,
      change_branch_code_format

What changes
Every branch gets a short ID in the company's format (numbers 001,
letters MLP, or letters and numbers MLP01), unique in the company.
Existing branches were numbered 001, 002... oldest first. The Owner
may type an ID; left empty, the next free one is filled in. The
format locks once a branch exists; "Change format" gives every branch
a new ID in the new format after a confirmation. For now the ID shows
on the branch list and branch page only (DL-2777).

What could go wrong
- Two branches get the same ID.
- Changing the format loses the old IDs.
How we guard against it
- The database refuses a second branch with the same ID in one
  company, even two saves at the same moment. Tested.
- Old IDs are not kept on the branch after a format change (they stay
  in the activity log, which records every change). The screen asks
  first and says how many branches change.

Can it be undone?
The format change is not undone by a button: the Owner can change the
format back (new IDs again) or type each ID by hand.

Recommendation
Approve.
```

```
TC-P9M7-03  ·  Branch contact email and branch head
Phase list item: Standard v4.1 section 3.3, Tier C (schema, permissions)
Area: branches.contact_email, branches.head_staff_id,
      app.admin_save_branch_std

What changes
Each branch gets a contact email (required when the branch is saved
from its screen) and a head: one of the company's staff, or nobody
yet. The Owner chooses the ID and the head; the branch's manager may
change the contact email, as they may change the phone today.

What could go wrong
- A head from another company.
- A branch manager changes what only the Owner may.
How we guard against it
- The database refuses a head who is not staff of the same company,
  even when written directly. Tested.
- A manager changing the ID or head is refused. Tested.

Can it be undone?
Yes: both are edited on the branch page.

Recommendation
Approve.
```

```
TC-P9M7-04  ·  "This branch uses a different format"
Phase list item: Standard v4.1 sections 3.4, 3.5, Tier C (schema, permissions)
Area: branches.uses_own_format and override_* columns,
      app.admin_save_branch_format, getRegionalSettings

What changes
A switch on the branch page. When on, the branch may have its own
country, state, phone code, time zone, time, date and number format.
Anything left as "Inherited from company" is stored as nothing, so a
later company change still reaches the branch. Switching off clears
them all. The switch is on the branch page once the branch exists
(DL-2777). The regional settings helper now gives the branch's value
where set, else the company's.

What could go wrong
- The company value is copied into the branch and later company
  changes do not reach it.
- A person changes another company's branch.
- A branch time zone is expected to move day close or auto-cancel.
How we guard against it
- A value equal to the company's is stored as nothing. Tested.
- Only this company's Owner, or a role given the new permission, for
  a branch it can see. Tested.
- The form says plainly: day close, auto-cancel and reports across
  branches stay on the company time zone (DL-2769).

Can it be undone?
Yes: "Reset to company default", or switch it off.

Recommendation
Approve.
```

```
TC-P9M7-05  ·  New permission: change a branch's formats
Phase list item: Standard v4.1 section 3.4, Tier C (permissions)
Area: permission key access.branch_formats, my_access

What changes
A new permission, "Give a branch its own formats", off for every
built-in role. The Owner may give it to a custom role. A person with it
sees the branch list in the menu and can open only the formats part of
a branch they can see. The signed-in person's details now also carry
the company's words (no extra read).

What could go wrong
- A built-in role gets it without the Owner choosing.
How we guard against it
- The permission table test lists it as off for every built-in role.
  Tested.

Can it be undone?
Yes: switch it off in the role.

Recommendation
Approve.
```
