# Tier C review card: company and location logos from standard 6.1 §2.3 and §3.3

Decisions: DL-3370 to DL-3374. Migration: 20261212300500_std61_logos.sql. Tests: 20 database tests (99_std61_logos), 6 unit tests for the picture check, a browser test (upload, top bar, refusal, removal).

```
TC-P9M613-06  ·  Square logos for the company and each location
Phase list item: Standard 6.1 §2.3, §3.3, Tier C (database schema, file storage)

What changes
- The Super Admin can add a square company logo under Settings >
  Company. It shows at the top of HomeDesk for everyone in the company.
- Each location can have its own square logo (Super Admin or that
  location's manager). Without one, the company logo is shown.
- Pictures must be square, PNG, JPEG or WebP, at least 64 pixels wide
  and up to 512 KB. Anything else is refused with a clear message.

What could go wrong
- A wrong picture uploaded: it can be replaced or removed at once.
- Logos are stored privately: only the company's own signed-in people
  can see them; another company never can.
How we guard against it
- Storage takes a file only from someone allowed to change that logo,
  only into the company's own folder; stored files are never replaced
  or deleted (each upload is a new file). Every rule is tested.

Can it be undone?
Yes: remove the logo; the feature can be switched off in one step.

Recommendation
Approve.
```
