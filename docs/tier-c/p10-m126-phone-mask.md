# P10-M126 Tier C review card: hide phone numbers on screen (standard 6.1 section 12.6)

"P10" marks standard 6.1 work; "M126" is section 12.6. Decisions: DL-3470 to DL-3472, DL-5247 to DL-5249.
Migration: 20261227120100_std61_phone_mask.sql. Tests: 10 database tests in 99_std61_phone_mask,
4 unit tests in src/core/phone/mask.test.tsx, 1 on the customer page, 1 for the AI Assistant's read in 99_ai_assistant; customer, job, lead, money, referral and complaint
screen tests still pass.

```
TC-P10M126-01  ·  "Hide phone numbers on screen" company setting
Phase list item: Standard 6.1 section 12.6 (Ibrahim's answer 8)
Area: Database (schema), compliance data (personal contact data)

What changes
Company settings get a switch, "Hide phone numbers on screen", off for
every company. When the Owner switches it on, staff screens (customer list
and page, search, first-entry lookup, lead cards and lists, job sheet,
Pay Later list, promoters, new complaint, SMS message list) and the AI
Assistant's answers show only the last four digits,
for example "•••• 2345". Tapping to call still dials the full number.
Forms that change a number and the printed delivery slip keep the full
number. Nothing stored changes.

What could go wrong
- Staff cannot call a customer once masking is on.
- A form saves the masked text over the real number.
- Someone other than the Owner switches it.
How we guard against it
- The call link always carries the full number (tested). The order page
  now has one too.
- Masking is only applied where a number is shown; boxes and anything
  sent to the server keep the full number. Stored numbers are checked
  unchanged in the database test.
- Screens that are already open follow within half a minute, or when the
  person stops typing.
- Owner only, checked by the database as the person; audited.

Tested
99_std61_phone_mask (10), 99_ai_assistant, mask.test.tsx (4), 00_catalogue.

Can it be undone?
Yes. Switch it off and numbers show in full again within half a
minute.
```
