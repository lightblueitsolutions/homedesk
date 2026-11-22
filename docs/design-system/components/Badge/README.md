# Badge

A status, as a word. Badges are the main way an order's state travels across Reception, the department queue and the driver's phone, so they are written once and used everywhere.

## You provide

The label text and a `tone`. Pass a 12px `glyph` for every status badge; without one the badge falls back to a dot.

## Rules

- Every status badge is a **glyph plus a word**. Colour is the third signal, never the only one — a red/green pair alone does not survive colour blindness or a glance at a 5-inch phone in daylight.
- Tone maps to meaning, not to department: `warn` waiting on someone, `info` in motion, `brand` finished or paid, `danger` money or trust at risk, `neutral` cancelled and archived.
- Use the client's own stage names verbatim. HomeDesk does not rename a department's stages to fit a palette.
- `Count` is the numeric sibling: mono, tabular, for tab and rail counts. It never carries a tone.

## Don't

- Don't exceed three words. "Out for delivery" is the ceiling.
- Don't put a badge in a `primary` colour fill — statuses are tinted grounds, never solid brand.
