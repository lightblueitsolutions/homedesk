# Tier C review cards: photos on a complaint (Phase 3 step 10 follow-up)

Cards TC-P3M10-07 to 09, the open item of PR 61 ("complaint photos are not built"). Decisions: DL-1320 to DL-1327. Tests: 41 database tests (98_p3_complaint_photos: the door, two-company separation, storage reads, the record-first rule, direct statements refused, the limit, closed is final) and 8 screen and rule tests. Ibrahim's order of 23 Nov 2026 (merge everything, do not wait) approves these cards; the merge thread records that in docs/approvals.

```
TC-P3M10-07  ·  Complaint photos: who may add, see and remove
Phase list item: Phase 3, item 10 (complaints, photos)
Area: Permissions, database door, company separation

What changes
A complaint can carry up to 6 photos (JPG, PNG, WebP or HEIC, 5 MB
each). Adding and removing go through one server-only database door.
Only a person who manages complaints in the branch may add or remove.
Anyone who may see the complaint sees its photo list. A closed
complaint takes no new photo and loses none. Removing needs a reason
and moves the photo to the recycle bin (nothing is hard-deleted).

What could go wrong
- Another company, or a person who may not see the complaint, adds,
  removes or lists photos.
- A signed-in person changes a photo record with their own statement.
- A closed complaint's evidence is changed afterwards.
How we guard against it
- The door re-checks company, branch and permission in the database;
  a person who cannot see the complaint gets "not found". Tested with
  two companies, a cashier and field staff.
- The database refuses any direct update or insert of a complaint
  photo record, even from the Owner. Tested.
- Closed complaints refuse add and remove. Tested.

Can it be undone?
Yes. A removed photo stays in the recycle bin.

Recommendation
Approve.
```

```
TC-P3M10-08  ·  Complaint photos: the private file store rule
Phase list item: Phase 3, item 10 (complaints, photos)
Area: Storage rules, personal data

What changes
Photos use the existing private "attachments" bucket, in the
customer's folder: <company>/customers/<customer>/complaints/
<complaint>/<random>.<type>. The rule that decides who may open a
file now also understands complaint paths: the person must be in the
same company, must be allowed to see that complaint, and the file must
be recorded against that very complaint. Customer and job paths keep
exactly their old rule. Files are opened only by 10-minute signed
links. The browser may upload only to a path the person's own record
names, for an active customer.

What could go wrong
- A photo is opened by someone outside the complaint, or another
  company.
- The change to the shared path rule breaks customer or job files.
- A photo is stored with the customer's name or a guessable name.
How we guard against it
- Storage reads for a cashier and for another company's Owner return
  nothing; the branch manager's read works. Tested.
- The existing customer, job and order-upload tests still pass
  unchanged (customers, jobs, field, order uploads).
- The stored name is a random id and the type only; the file's own
  name is kept in the record, never in the path. Tested (a path
  outside the complaint's folder, or in another company's, is refused).

Can it be undone?
Yes. The rule can be put back; no file is moved.

Recommendation
Approve.
```

```
TC-P3M10-09  ·  Complaint photos: a "recorded" photo only counts when stored, and customer privacy
Phase list item: Phase 3, item 10 (complaints, photos)
Area: Personal data, customer removal

What changes
A photo record is saved first, then the file is uploaded. The list
shows a photo as finished only when storage really holds a file of the
recorded size; a record whose upload never finished shows as "not
finished" and is cleared away. The photo record carries the customer
id, so removing a customer's personal details (anonymise) erases the
record's name and queues the file for deletion from storage together
with the customer's other files.

What could go wrong
- A recorded photo that never arrived looks like evidence.
- A photo of a removed customer stays in storage.
How we guard against it
- A record with no file, or with a file of another size, shows as not
  finished and cannot be opened. Tested.
- The record carries complaint and customer ids (tested); the anonymise
  function erases every file record of the customer and queues its
  removal, unchanged.

Can it be undone?
No for anonymise (it is meant to be permanent, as for all customer
files). Adding and removing a photo can be done again.

Recommendation
Approve.
```
