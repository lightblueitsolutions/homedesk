# Tier C review card: the full company download (P22-M10)

From the finish plan, milestone M10. Decisions DL-6400 to DL-6407. No stored record is changed or removed.

```
TC-P22M10-01  ·  A Super Admin downloads everything of the company
Area: exports (migration 20270106000100, src/modules/export,
docs/reports.md section 6)

What changes
- A Super Admin can download all the company's records at any time:
  every list as a CSV file, all photos and staff documents, in zips.
  Today this is one long file without photos, that can stop early.
- HomeDesk asks for the password again, or a code from an email.
- Phone numbers are in it in full, also when they are hidden on the
  screens. Staff documents are in it.
- Passwords, codes, open customer links and HomeDesk's own records
  about the subscription are not in it.
- Every Super Admin is told when it is asked for and when it is first
  opened. Each opened zip is in the audit trail.
- One at a time, five in a day. The links work for that person only,
  for 24 hours, and end earlier when a customer is removed.

What could go wrong
- A zip saved on a computer can be passed on. HomeDesk cannot call it
  back.
How we guard against it
- Only a Super Admin, with a second proof, and the others are told.
- A zip whose counts are not right is never given out.

Can it be undone?
Yes. The page can be switched off in the next release.

Recommendation
Approve.
```
