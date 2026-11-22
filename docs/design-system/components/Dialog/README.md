# Dialog

A decision that needs confirming, or a short form that should not cost a page. Everything longer belongs on a page of its own.

## You provide

`title`, optional `description`, body children, and a `footer` holding the actions. `onClose` renders the close control and makes the scrim dismiss it.

## Rules

- Title the decision, not the object: "Cancel this order?" rather than "Cancel order".
- The description carries the facts the user needs to decide — order number, department, money already collected.
- Actions are right-aligned, cancel first, commit last. A destructive commit is a `danger` button and names the consequence: "Cancel and refund".
- Default width is 440px; `wide` (640px) is for a two-column form. Nothing in HomeDesk is wider.
- A destructive dialog never pre-focuses its destructive button.
- One dialog at a time. A dialog that opens a dialog is a page.
