# Next steps: the rules in plain words

Built in finish plan milestone M9 (decisions DL-6340 to DL-6357). The tests: `99_m9_next_steps.test.sql`,
`src/modules/next-steps`, `tests/e2e/next-steps.spec.ts`.

## 1. What the Owner writes (Settings, Next steps)

- A suggestion belongs to one workspace: a name for the list, when it shows, what staff should suggest, and
  what the button does.
- **When**: after an order is finished (at first), after a first entry is saved, after a rating of 4 or 5
  stars, or after a recurring order has ended.
- **The button**: start a recurring order, new order in another workspace, send a message, add a follow-up
  call, or no button.
- **Only without a recurring order** (on at first): not shown to a customer who has one in that workspace.
- Each suggestion can be switched off, also when what it led to is closed by now. Nothing is deleted.
- The list says so when a suggestion that is on can't come up: a feature, a message or a workspace is off.
- **An answer is needed**: one switch for each workspace, off at first.
- Only the Owner changes any of this. Every change is in the activity log.

## 2. When a suggestion shows, and to whom

- For seven days after the moment, until somebody answers it. Never for a moment from before the suggestion was
  written, switched on again, or changed in when or to whom it shows or what its button does. So it does not come up on
  old orders. Better words alone change nothing.
- To the desk of the location, and to the field person who did the order, on their phone.
- After a rating only to people who may see ratings: the suggestion would tell of the rating.
- Never on a cancelled order, and not for a customer who was removed.
- Never what can't be done: a feature that is off, a location or workspace that is closed, a message that is
  switched off, a message or a new order for a customer without a number, or anything while the company is
  read-only.
- A customer with a "do not contact" flag gets no suggestion that calls them, writes to them or repeats by
  itself. A plain text may show, but no day to call back is offered or taken.

## 3. The answers

- **Done**, **Not now** or **The customer said no**. One answer for one suggestion on one order: the first one
  stays, and it is never changed or deleted.
- "The customer said no" needs a reason; "Another reason" needs words. A day to call back can be given.
- "Create recurring order" and "New order in …" open the form for the same customer, filled in. Saving the form
  writes "done" and names what was made, when it is for that customer in the workspace that was suggested. When that does not arrive, the order is saved all the same and the suggestion waits.
- A message is shown first and opened in WhatsApp by a person; opening it writes "done".
- A follow-up call, or a day to call back, stands on the Follow-up list at 9:00 of that day; for today, after
  nine, an hour from now, but before the day is over.
- **Who can't do what is suggested leaves it to the office**: they can write down that the customer said no,
  but not "done" or "not now", so the office still sees it. A field person has no office forms on the phone.
- They come up one after another, each by itself once in a browser tab. Until it is answered, each waits as a
  line on the page.
- What a customer said, in words, is in the answer alone, not in the activity log. It goes when the customer's
  details are removed; nothing else in an answer ever changes.
- An answer after a rating is read only by people who may see ratings there, and by who gave it. The rule itself is
  read only by people who may see ratings. A follow-up call that comes of it looks like every other: its words are
  the Owner's, and the form says not to mention the rating in them.

## 4. Where an answer is needed

- The desk can't close the suggestion without an answer.
- It never holds anybody on the phone pages of field staff, whatever they are in the office; nor somebody who
  can't do what is suggested; nor anybody while the network is away, when the answer takes longer than eight
  seconds, or when HomeDesk refuses it for a reason they can't repair.

## 5. Customers who said no

- Recurring orders, "Said no", has a second list: customers who said no when a next step suggested a recurring
  order, once for each workspace, newest answer first.
- A customer leaves it when they have a recurring order in that workspace after all, at any location, or when
  their details are removed.
- It follows the search, the workspace and the location chosen above it. While a kind of recurring order is
  chosen it is away, because a refusal has no kind.
- It follows the reader's own rights: the desk of the location, or the person who wrote the answer.
