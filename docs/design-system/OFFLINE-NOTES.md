# HomeDesk Design System — offline copy

`project/` is the complete design system, exactly as it is stored in the live artifact. Start at `project/README.md` — that is the brand book, and everything else hangs off it.

```
project/
  README.md                 the brand book: content rules, visual foundations, iconography, the logo
  navigation.md             the left rail, in depth
  patterns.md               recurring screens, densities, empty/loading/error, permissions
  tokens.json               every token: 32 colours × 2 themes, 15 type styles, spacing, radius, shadow, size
  tokens.css                the same tokens compiled to CSS custom properties and @font-face rules
  design-system.json        the index the artifact reads (titles, libraries, asset records)
  fonts/                    3 self-hosted woff2 files — DM Sans 500/700, Inter variable (latin)
  assets/Logos/             7 SVGs: the mark, 3 wordmark inks, 3 lockups, plus a README
  components/
    bundle.js               all components as one classic script — assigns window.HomeDesk
    bundle.css              their styles; every value is a token
    index.d.ts              props, documented
    <Component>/README.md   when to use it, what you provide, the don'ts
    <Component>/preview.html a live example
```

## Two things that differ from the artifact

1. **Image paths.** In the artifact the logo SVGs are stored outside the file tree and the previews load them from `/_blob/<id>`. In this copy those are rewritten to `../../assets/Logos/<file>.svg` so they resolve from disk. Nothing else was changed.
2. **Preview preloading.** Inside the artifact each `preview.html` is rendered in a frame that has already loaded the tokens, the stylesheet, React and the bundle. Opened straight from disk, a preview renders blank. To run one locally, serve the folder and add five lines to its `<head>`:

```html
<link rel="stylesheet" href="../../tokens.css">
<link rel="stylesheet" href="../bundle.css">
<script src="https://cdn.jsdelivr.net/npm/react@18.3.1/umd/react.development.js"></script>
<script src="https://cdn.jsdelivr.net/npm/react-dom@18.3.1/umd/react-dom.development.js"></script>
<script src="../bundle.js"></script>
```

Serve it with `python3 -m http.server` from the `project/` folder — `file://` will block the font and image loads.

## Using the components in a product

```html
<link rel="stylesheet" href="tokens.css">
<link rel="stylesheet" href="components/bundle.css">
<script src="react.js"></script>
<script src="react-dom.js"></script>
<script src="components/bundle.js"></script>
```

`window.HomeDesk` then holds `Sidebar, PageHeader, Button, Badge, Count, Field, Input, Select, Card, StatTile, DataTable, Tabs, StageTrack, Dialog, Icon, cx`. Set `data-theme="dark"` on `<html>` for the dark theme; `light` is the default and needs no attribute.

## Fonts

All three files are licensed under the SIL Open Font License 1.1 and may be embedded and self-hosted commercially (Inter's licence text is in `fonts/Inter-OFL.txt`). DM Sans is the logo face only. Inter is every word and figure of the interface, with tabular figures for numbers.
