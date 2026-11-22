# Field

Label, control, and one line of help. Reception types all day, so a field is 36px tall, left-aligned, and never moves when it errors.

## You provide

A `label`, the control as children (`Input`, `Select`, or your own), and either a `hint` or an `error` — `error` replaces `hint` in the same slot, so nothing below shifts.

## Rules

- Label every control. A placeholder is an example, never a label; it disappears the moment someone types.
- `required` marks the field with `danger`; validate on blur, not on keystroke.
- Money, quantities, order numbers and IDs use `mono` — tabular figures line up down a column and read correctly over a phone.
- Hints state the rule before the user breaks it ("Advance cannot exceed the order total"), and errors state what to do about it.
- Disabled means a record is locked, not that a user lacks permission. Hide what a role cannot touch.
- Group related fields in a `Card`, two columns on desktop, one on a phone. Keep `space-4` between fields and `space-1.5` between a label and its control.
