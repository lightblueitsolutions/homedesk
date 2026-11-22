# Tabs

Views of the same list. Tabs filter; they never navigate somewhere else.

## You provide

`items` with an optional `count` per tab, the current `value`, and `onChange`.

## Rules

- Tabs sit on the `PageHeader` rule, never floating in a panel.
- Five tabs at most, ordered by how often they are opened, with the default view first.
- Counts belong on tabs that represent work waiting ("Unpaid 6"). Leave the terminal view ("Completed") uncounted — nobody acts on it.
- The active tab is `brand-strong` text over a `brand` underline: colour plus shape.
- Changing a tab must not change the page title or the primary action.

## Don't

- Don't use tabs for things that live at different URLs — that is the `Sidebar`.
