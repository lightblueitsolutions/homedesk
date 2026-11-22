# Button

Every committing action in HomeDesk. Four variants, three heights, all on `radius-md`.

## You provide

Label text as children, an optional 16px `icon`, and `onClick`. An icon-only button requires `title` — it is both the tooltip and the accessible name.

## Rules

- One `primary` per screen region, on the action that commits: Create order, Collect payment, Verify and lock. Everything else is `secondary` or `ghost`.
- `primary` is `brand` with `on-brand` text. Never white text on brand green — it does not reach 4.5:1.
- `danger` is outline-only in both themes, because the light-theme `danger` is dark and the dark-theme one is light; an outline reads the same in both. Destructive work happens in a `Dialog`, never on a single click in a table row.
- Size by density: `sm` (32px) in toolbars and table rows, `md` (36px) everywhere else, `lg` (44px) for the committing action on a form and for every control a driver taps on a phone.
- Disabled is for a rule the user cannot satisfy right now. If the reason is not obvious from the screen, say it in a hint beside the button rather than leaving a dead control.

## Don't

- Don't stack two `primary` buttons side by side; the second one is `secondary`.
- Don't use `radius-pill` on a button — pills are badges and counts only.
