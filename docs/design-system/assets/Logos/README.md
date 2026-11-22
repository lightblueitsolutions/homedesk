# Logos

Seven files, all SVG, all final artwork. The mark is as supplied; the wordmark and lockups are built from it to the geometry on the Logo page.

| File | Use |
| --- | --- |
| `homedesk-mark.svg` | The supplied app mark: a rounded square filled with the brand gradient (`#34c896` → `#9ee870`, top-left to bottom-right) carrying a white house-and-plus. App icon, favicon, collapsed rail, avatars. |
| `homedesk-wordmark.svg` | "HomeDesk" alone — "Home" in `#0d1b2a`, "Desk" in `#34c896`. |
| `homedesk-wordmark-reversed.svg` | The same, "Home" in white, for dark grounds. |
| `homedesk-wordmark-mono.svg` | Both words in `#0d1b2a`, for one-ink printing. |
| `homedesk-lockup-horizontal.svg` | Mark + wordmark. The default logo. |
| `homedesk-lockup-horizontal-reversed.svg` | The same for the rail and dark decks. |
| `homedesk-lockup-stacked.svg` | Mark above wordmark, for square and centred placements. |

**Ink.** None of these inherit `currentColor` — every file carries its own fills, so they cannot be tinted by CSS and must never be. The mark paints its own gradient; the wordmark carries `#0d1b2a` (the `wordmark-ink` token) and `#34c896` (`brand`). For a dark ground, swap the file rather than filtering the artwork.

**Type.** The wordmark is DM Sans — "Home" at 700, "Desk" at 500, tracking `-0.025em` — converted to outlined paths, so it renders identically with no webfont loaded. DM Sans is also shipped in `fonts/` and declared as the `wordmark` family in `tokens.json`, purely so the lockup can be rebuilt at a new size or in a new variant. It is not a UI face: no product text is ever set in DM Sans.

**Geometry.** Type size is 0.744 × the mark's height, the gap is 0.235 × the mark's height, and the wordmark's cap band centres on the mark's centre. Clear space is a quarter of the mark's width. Minimums: mark 24px, wordmark 80px wide, horizontal lockup 120px wide.
