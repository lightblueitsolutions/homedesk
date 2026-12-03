HomeDesk is an operations platform for multi-branch service businesses of any kind: reception, departments, order stages, delivery and field work, payment collection, cash handover and analytics, for owners who manage at a distance and staff who work a counter all day. Build for that: dense, legible, fast, and the same on every screen.

The two greens are the product's identity and they are fixed — `brand` `#34c896` and `accent` `#9ee870`, exactly as they appear in the logo, in both themes. Everything else in this system exists to stay out of their way.

## One system, every industry

HomeDesk is multi-tenant and industry-agnostic. The same screens run a home-services company (Plumbing, Electrical, Appliance repair, Deep cleaning), a restaurant delivery chain (Kitchen 1, Kitchen 2, Catering, Takeaway), a laundry (Pickup, Wash, Press, Delivery), a pharmacy chain (Counter, Delivery, Wholesale), a diagnostics network, a courier, a salon chain. Nothing here is designed for one of them.

Three rules keep it that way, and they outrank any screen-level decision:

1. **The product's own nouns are generic.** Customer, order, job, department, stage, branch, driver, payment, handover. Never an industry noun — no patient, no dish, no garment, no prescription — in a component name, a prop, a token, a default label or a placeholder. A tenant may relabel what they see; the system's vocabulary does not move.
2. **Departments and stages are tenant data.** The client names and orders both. The system renders whatever it is given, in the client's words, and never ships a built-in list of either.
3. **Industry appears only in examples.** Every preview in this system is set in a different trade on purpose — home services, restaurant delivery, laundry, appliance repair, pharmacy delivery — so nobody mistakes an example for a specification. Read them as "and so on", not as "this is what HomeDesk is for".

## Content fundamentals

- Write in the second person and the imperative: "Assign a driver", "Collect the advance". Say what happens, not what the system does.
- Sentence case everywhere — buttons, labels, headings, table headers, dialog titles. The only uppercase is the `eyebrow` style, and the component applies it.
- Name actions after the work, not the CRUD: "Collect payment", "Verify and lock", "Hand over cash" — never "Submit", "Save", "OK".
- Use the tenant's own words for departments, stages and roles. Nothing in this system renames a tenant's workflow, and nothing assumes what trade they are in.
- Money is written with the symbol, a space, and grouped digits: `₹ 4,250.00`. Always two decimals in tables so columns align. Order and job numbers keep their prefix: `HD-20481`.
- Dates are `20 Nov`, times are `4:12 PM`, and anything under an hour old is relative: "2 minutes ago". Never show a raw timestamp to a counter staff member.
- Empty states say what to do next, with the action that does it: "No orders in this stage. Create one from Reception."
- Errors say what to do; they never blame. "Advance cannot exceed the order total" — not "Invalid input".
- No emoji anywhere in the product. No exclamation marks.

## Visual foundations

**Colour.** `surface-page` behind, `surface` for panels, `surface-sunken` for table headers and wells. Text is `ink`, `ink-secondary` and `ink-muted` — nothing lighter carries words. `line` separates, `line-strong` outlines anything interactive. `brand` is a **fill**: pair it with `on-brand` and never set it as text or as a meaningful icon on a light surface — that job belongs to `brand-strong`. `accent` is rationed: progress fill, a second chart series, the rail's focus ring, incentive callouts. Nothing in the UI is a gradient; the gradient lives in the logo and stays there.

**Status.** `warn` is waiting, `info` is in motion, `brand`/`success` is finished or paid, `danger` is money or trust at risk, `neutral` is cancelled. Those five meanings hold whatever the tenant calls the stage. Every status ships a glyph **and** a word — `danger` and `success` sit two luminance steps apart so they separate in greyscale, but colour is never the only channel.

**Themes.** Light is the default for reception and office screens; dark is for the dispatch wall and night shifts. The rail is dark in both. Every text token in this file holds at least 4.5:1 on the grounds its usage note names, in both themes; borders, focus rings and meaningful icons hold 3:1.

**Type.** Two faces and one rule. **DM Sans** is the logo only — it appears in the wordmark and nowhere else. **Inter** is every word and every figure of the interface (decided DL-190). Every number a person compares — money, counts, IDs, timestamps in a track, timers — uses the `--font-figures` token, which is Inter with tabular figures (`font-variant-numeric: tabular-nums`), so columns align. `--font-mono` is a system monospace for real code only (typed codes, change logs). `body` (14px) is the default; drop to `body-sm` only in dense tables. One `display` per page, in `PageHeader`. **Rule for all future work: set type only through the `--font-sans`, `--font-figures` and `--font-mono` tokens; never write a font family by name in a screen or component.** Weights stop at 800 and there is no italic.

**Spacing.** A 4px grid. `space-4` pads panels and table cells, `space-3` dense ones, `space-6` between page sections. `space-12` is the largest step in the system and it exists for empty states. Resist air: an operator reading twenty orders wants them on one screen, not three. If a layout looks sparse, the panel is too wide, not under-padded.

**Radius.** Controls `radius-md` (10px), panels `radius-lg` (14px), overlays `radius-xl` (18px), badges and counts `radius-pill`. Nothing is square and nothing is a lozenge; every corner the eye meets is rounded by the same hand.

**Borders and shadows.** Structure comes from borders. A resting panel is `line`; only `StatTile` and the sticky header carry `shadow-raise`; `shadow-pop` is for menus and `shadow-modal` for dialogs. There is no third elevation.

**States.** Hover changes fill and, on panels, cards and buttons, lifts with a soft shadow (DL-2003). Focus is a 2px solid `focus` ring at `space-0.5` offset — `focus-rail` inside the rail — and it is never removed. Selected rows are `brand-soft`. Disabled is 45% opacity and reserved for a rule the user cannot satisfy; what a role cannot do is hidden, not greyed.

**Layout.** Rail left at `rail-width`, content right, capped at `page-max` — wider screens gain gutter, not column. `PageHeader`, then the content, with `space-6` between sections. Tables run full width; forms run two columns on desktop and one below 720px. Driver, technician and other field screens are single-column with `control-lg` controls throughout.

**Motion.** Updated 3 Dec 2026 (DL-2000, DL-2003): Ibrahim approved the prototype look, which overrides the earlier "colour and width only" rule. Panels, cards and number tiles lift 2px with `shadow-pop` on hover; buttons press to 96.5% and leave a ripple; tabs have one thumb that slides; pages, dialogs and new cards rise in once (under half a second); primary buttons, switches that are on, the tab thumb and tile top lines drift slowly between the logo icon's green and lime (`--grad-logo`, 14s). There is no gloss and no sweep of light. Still true: nothing moves while a person is reading a number (live timers and amounts only change their digits), and with reduced motion asked for by the device, every movement stops and the colours stay. The layer is `src/core/ui/look.css` with `src/core/ui/MotionLayer.tsx`.

## Iconography

Lucide, 20px, 1.9 stroke, round caps, `currentColor`. 16px inside buttons and dense rows, 12px inside badges, 24px in the rail's brand block. One icon per idea across the whole product: a department's icon in the rail is the same icon on its page and in its badge.

The brand ships no icon set of its own, so Lucide is the substitute — it matches the logo's stroke weight and corner geometry. The bundle inlines a small Lucide-idiom subset so previews and components never reach for a CDN; product code installs `lucide-react` and passes those nodes into the same props.

## The logo

The logo lives in `assets/Logos` as finished artwork, in seven files: the supplied mark, the wordmark in three inks, and three lockups. Use the files — see `components/Logo` for every form and the geometry behind them.

The wordmark is "Home" in `wordmark-ink` `#0d1b2a` and "Desk" in `brand` `#34c896`, set in DM Sans at 700 and 500 with `-0.025em` tracking, converted to outlines. `wordmark-ink` is a logo colour, not a text colour — it is not `ink`, and nothing else in the product uses it. On dark grounds swap to the reversed file; never recolour the artwork with CSS.

The default logo is the horizontal lockup. The mark alone takes over below 120px and in the collapsed rail. There is no tagline in any lockup and no approved tagline yet; when one exists it sits outside the clear space, never inside the artwork.

## Building a screen

1. `Sidebar` on the left, filtered to the user's role — see `navigation.md`.
2. `PageHeader` with breadcrumbs, one `primary` action, a `meta` pulse row, and `Tabs` if the page is one list in several views.
3. The work: `DataTable` for lists, `Card` for panels, `StatTile` rows for dashboards, `StageTrack` in an order's detail.
4. Decisions in a `Dialog`; everything longer gets its own page.

Three rules override any of the above. **Every screen must be usable by a staff member with no training and no owner present** — if a screen only works because someone knows a trick, it is not finished. **Every screen must work for a second branch**: nothing hard-codes a branch, a department, a stage name or a role. And **every screen must work for a second industry**: if a label, an icon or a column only makes sense for one trade, it belongs in tenant configuration, not in the build.
