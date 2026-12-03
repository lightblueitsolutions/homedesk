# Tier C review card: the approved look on the money and pay screens

From the screen-group restyle (group 3, money and pay), after the approved-look foundation (PR 98). Decisions: DL-2060, DL-2061. Files: one stylesheet per module; the Tier C ones are `src/modules/money/components/money.css`, `src/modules/earnings/components/earnings.css` and `src/modules/loyalty/ui/loyalty.css`.

```
TC-P3M60-01  ·  Money, earnings and points screens take the approved look
Phase list item: interface (approved look), visual only
Area: stylesheets of the money, earnings and loyalty modules

What changes
Only colours, corners, shadows and short movement on the money,
earnings, driver pay and points screens, so they match the approved
prototype. No word, button, field, amount, rule or order changes.

What could go wrong
- A style change hides or changes how money, points or pay work.
- An amount becomes hard to read.
- The screens scroll sideways or move for someone who asked for less
  motion.
How we guard against it
- The change is styles only: no screen code, no database, no
  permission or login line. The pull request lists every file and
  each is a stylesheet or a document.
- Amounts keep their size or get bolder; dark text stays on green.
- The browser checks for sideways scroll run at every width, and the
  reduced-motion rule stops every movement.

Can it be undone?
Yes: remove the styles block at the end of each stylesheet.

Recommendation
Approve. Visual only, and it is the look Ibrahim approved.
```
