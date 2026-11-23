# Tier C review cards: pin code areas, route batches, photo checklist, technician card (Phase 3 step 11)

Cards from the step 11 thread (PR for branch claude/project-thread-37m29b). Decisions: DL-956 to DL-965. Tests: 77 database tests (98_field_extras: pin lists, the outside-area reason, the checklist rule on every path, photos counting only when stored, staff pictures, two-company separation), 11 more in 80_field for the technician card, 13 model and 29 screen tests.

```
TC-P3M11-01  ·  Checklist photos are compliance data
Phase list item: Phase 3, Tier C (compliance data, storage)
Area: Photos taken on a job, and the rule that blocks completion

What changes
A job can have a photo checklist per workspace. Required photos must
be taken before the job moves forward. Photos are saved as job files
in the company's own private folder.

What could go wrong
- A photo counts although the file never reached storage.
- Someone removes the last required photo without a trace.
- A person sees or adds photos on another company's job.
How we guard against it
- A photo counts only when storage holds it at the recorded size.
- Removing needs a reason and is logged; removing the last needed
  photo of a completed job is refused.
- Every table and function checks the company; tested with two companies.
Can it be undone?
Yes: turn the checklist items off in Settings. No photo is deleted.
Recommendation
Approve.
```

```
TC-P3M11-02  ·  Staff picture on the public tracking page
Phase list item: Phase 3, Tier C (permissions, public page)
Area: Technician card

What changes
Staff can have a small picture (at most 100 KB). The customer's
tracking page shows it with the name only when the company has driver
details switched on.

What could go wrong
- A picture shows on a tracking page when driver details are off.
- A person changes someone else's picture.
- The picture is read through the normal staff list.
How we guard against it
- The picture route checks the tracking link and the driver-details
  switch; the image column is not readable by the app's normal reads.
- Only the person, the Owner, or a person with staff management who can
  see that staff record (and a non-elevated role) can set or remove it;
  only people who can see the record can read it. Tested.
Can it be undone?
Yes: remove the picture, or switch driver details off.
Recommendation
Approve.
```

```
TC-P3M11-03  ·  Pin code lists and the outside-area log
Phase list item: Phase 3, Tier C (permissions)
Area: Branch service area

What changes
Owner or branch manager keeps a list of served pin codes per branch.
Entering an outside address warns and asks for a reason; the reason
is logged. Nothing is blocked. Batch dispatch records the fixed reason
"Same route batch" for the vehicle clash check, and says so on screen.

What could go wrong
- A wrong person edits a branch list.
- A false "outside" log is written for an unrelated job.
How we guard against it
- Save is limited to the Owner or that branch's manager; removals are
  logged. The log needs a job the person can see, made within 10
  minutes, whose pin is really outside the list. Tested.
Can it be undone?
Yes: edit the list back.
Recommendation
Approve.
```
