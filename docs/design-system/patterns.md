# Patterns

Recurring screens, built from the components. Use these before inventing a layout. Each one is written in generic nouns on purpose — order, job, customer, department — because the same screen serves a plumbing company, a cloud kitchen, a laundry and a pharmacy chain without a line changing.

## Reception queue

`PageHeader` (title, branch in breadcrumbs, `primary` "New order", `Tabs` by stage) over a full-width `DataTable`. Columns: order code, customer, department, stage badge, total, due, row menu — the department column carries whatever the tenant configured, whether that reads Kitchen 2, Plumbing or Pickup. Default 48px rows. Selecting a row opens a right side sheet, not a new page — reception does not lose the queue.

## Order detail

`PageHeader` with the order code as title and the customer as breadcrumb, then `StageTrack` horizontal, then two columns: the department's own fields in a `Card` on the left, payment history and delivery in `Card`s on the right. The committing action for the current stage is the header's `primary` button and it is labelled with the stage it moves to.

## Dashboard

A row of three or four `StatTile`s, then at most two panels: today's exceptions (unpaid, overdue, unassigned) as a dense `DataTable`, and department volume as a chart. An owner reading from a phone gets the tiles and the exceptions; nothing else is above the fold.

## Payment and handover

Payment is a `Card` with the history as rows and the balance in the footer. Recording a payment is a `Dialog`: amount (`mono`), mode (`Select`), and the person collecting. A handover batch is a locked record — once verified it renders read-only with a `neutral` badge and the verifier's name; unlocking is a `danger` dialog, logged.

## Field screens — drivers, riders, technicians

One column, `control-lg` controls, `body` never smaller than 14px, each job a `Card` with the customer, the address, one `primary` action for the next stage, and a payment row. The same screen serves a delivery rider, a plumber and a sample collector; only the stage labels differ. The rail collapses to icons by default on these screens. No table ever renders on a phone — a table becomes a list of cards.

## Density

Three densities, chosen by who is watching: **working** (48px rows, `space-4`) for staff doing the task, **monitoring** (`dense`, 40px rows, `space-3`) for a screen left open all day, **field** (`control-lg`, single column) for a phone. Pick one per screen and keep it; a page that mixes densities reads as two products.

## Empty, loading, error

Empty states are centred in the panel at `space-10`, one sentence of what is missing and one `primary` button that fixes it. Loading holds the layout — skeleton rows at the real row height, never a spinner that collapses the page. An error keeps the surrounding page working and puts the failure in the panel that failed, in `danger-soft` with the retry action in it.

## Permissions

The system hides what a role cannot do; it does not grey it out. A permission check that produces a disabled control is a design error — the only disabled controls in HomeDesk are those blocked by a rule the user could satisfy (an unfilled field, a locked batch), and the reason is always on screen.
