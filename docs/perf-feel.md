# How HomeDesk feels: perceived performance (standard 8.1 section 25)

This file records the standard 8.1 section 25 work: the shared parts every screen uses, the rules
for using them, and the section 25.7 measures before and after.

## The six shared parts (section 25.8)

All live in `src/core/ui` and are exported from `@/core/ui`. Their look is in `src/core/ui/feel.css`.

| Part                  | File                 | What it does                                                                                                                                                                                                                                                                                                                                                                                       |
| --------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Skeleton              | `skeleton.tsx`       | Grey blocks with one shared shimmer: `Skeleton`, `SkeletonText`, `SkeletonAvatar`, `SkeletonCard`, `SkeletonTile`, `SkeletonChart`, `SkeletonTable` / `SkeletonTableRows`, `SkeletonList`, `SkeletonForm`, and `PageSkeleton` (whole-screen shapes: page, dashboard, table, list, board, detail, form, settings, phone). Server-safe, so an area's `loading.tsx` shows it on the very first paint. |
| ReservedImage         | `reserved-image.tsx` | Fixed space (width and height, or aspect ratio), blurred tiny preview or main colour, 250 ms fade-in, lazy loading unless `priority`.                                                                                                                                                                                                                                                              |
| ActionButton          | `action-button.tsx`  | Same look as Button. Busy at once (spinner and "Saving…"), disabled while busy (no double save), pressed state, short "Saved" tick. Either tracks `onAction` itself or takes `busy` from the screen.                                                                                                                                                                                               |
| useOptimisticMutation | `optimistic.ts`      | Changes the screen first, then saves. Exact roll back of only the failed change, error message with Try again using the same one-time key. Only for `status`, `toggle`, `pin`, `note`, `reorder`, `smallEdit`. Refuses the never-list.                                                                                                                                                             |
| DataTable / DataList  | `data-view.tsx`      | Grey rows on first load, old rows kept (dimmed) while refreshing, stable keys, a row redraws only when its own data changed, new rows fade in. `DataTable` replaces the design-system table (same look and columns).                                                                                                                                                                               |
| Toast and alert layer | `toast.tsx`          | `<Toaster />` is mounted once in the root layout. `toast.success / info / error` float over the page and never push it. Errors stay until closed. `AlertSlot` keeps a fixed space for an in-page message.                                                                                                                                                                                          |

## Rules for every screen (section 15, added in 8.1)

1. Every area has a `loading.tsx` whose `PageLoading shape` matches the real screen.
2. Every picture uses `ReservedImage` (or `next/image` with fixed size for our own static files).
3. Every button that saves, sends or changes something is an `ActionButton` (or shows the same busy state).
   **Saved feedback (Ibrahim, 20 Dec 2026, DL-5140):** the save button itself reads Save, then
   "Saving…" (disabled), then "Saved" with a small green animated tick at the top right of its card,
   then Save again after about 2 seconds or as soon as a box in that card is changed. Never put a
   separate "Saved." note beside a button. When the server can refuse without throwing, pass
   `done={saved}` (true only when the save worked). For a save with no button to change (a switch
   that saves when flipped, a dialog that closes), put `<SavedSignal show={saved} />` where the note
   would have been; for an ok message pass it through `isSavedNote()` so a plain "Saved." becomes
   the tick and other news stays in words. Settings sections use `SectionSave` (already does this).
   The tick comes from `flashSavedTick` (`saved-tick.ts`); never copy it into a screen.
4. Optimistic changes only through `useOptimisticMutation` and only for the low-risk kinds. **Never** for money, billing, staff pay, financial figures, sensitive records, permissions or roles, or deletes that cannot be undone. A test (`tests/unit/perceived-performance.test.tsx`, "never-list scan") fails the build if a money, pay, points, plans, roles or console screen imports the hook, or if any call names a never-list kind.
5. Filters, tabs and sorting change only the list they belong to, keep the scroll position and what was typed, and keep the old rows visible (dimmed) while new ones load.
6. Messages use the toast layer or an `AlertSlot`; nothing pushes the page down when it appears.

## Measures (section 25.7)

Lab numbers, not live ones: measured in GitHub Actions with a throwaway local database and the
demo data, never against the live site (Ibrahim's rule: previews use the live database). Each
figure is the median of 3 runs. "4G" is throttled in Chrome (150 ms delay, 1.6 Mbit/s down,
750 kbit/s up); "fast" is the runner's own network. Script: `tests/perf-feel/feel.spec.ts`
(workflow `perf-feel.yml`, on measure branches only). Raw results: project files
`perf-feel/*.jsonl`.

- **Before**: main on 16 Dec 2026 (run 49877996504; repeated as run 49887606453).
- **After**: all twelve area pull requests together, with the loading-frame fix of DL-4902
  (run 49893869102). The first after run, without that fix, was 49886078764.
- **First content**: first text or picture painted (browser first-contentful-paint).
- **Layout shift**: CLS while the page loads; the goal is 0.1 or less.
- **Tap to response**: the browser's own measure of a click to the next paint (Event Timing).
- **Full load**: the real content on screen with no loading blocks left.
- **In-app click to ready**: a menu click inside the app until the new screen is ready.

### Throttled 4G (before → after)

| Screen             | First content | Layout shift (CLS) | Tap to response | Full load      | In-app click to ready |
| ------------------ | ------------- | ------------------ | --------------- | -------------- | --------------------- |
| Home               | 552 → 592 ms  | 0.002 → 0.002      | 32 → 24 ms      | 845 → 909 ms   | 328 → 335 ms          |
| Orders board       | 552 → 592 ms  | 0.001 → 0.001      | 48 → 56 ms      | 833 → 909 ms   | 488 → 225 ms          |
| Leads              | 552 → 596 ms  | 0.001 → 0.001      | 56 → 64 ms      | 840 → 897 ms   | 196 → 199 ms          |
| Customers          | 868 → 592 ms  | 0.001 → 0.032      | 40 → 48 ms      | 898 → 3354 ms  | 487 → 868 ms          |
| Money statement    | 556 → 596 ms  | 0 → 0              | 24 → 40 ms      | 831 → 904 ms   | 491 → 214 ms          |
| Settings           | 628 → 312 ms  | 0.003 → 0.003      | 32 → 48 ms      | 2599 → 2734 ms | 213 → 231 ms          |
| Field home (phone) | 524 → 576 ms  | 0.007 → 0.007      | 16 → 32 ms      | 821 → 872 ms   | 327 → 332 ms          |

### Fast network (before → after)

| Screen             | First content | Layout shift (CLS) | Tap to response | Full load    | In-app click to ready |
| ------------------ | ------------- | ------------------ | --------------- | ------------ | --------------------- |
| Home               | 232 → 208 ms  | 0.101 → 0.101      | 32 → 56 ms      | 443 → 477 ms | 331 → 332 ms          |
| Orders board       | 176 → 184 ms  | 0.082 → 0.082      | 32 → 24 ms      | 416 → 445 ms | 323 → 330 ms          |
| Leads              | 184 → 168 ms  | 0.042 → 0.042      | 32 → 32 ms      | 385 → 447 ms | 105 → 90 ms           |
| Customers          | 416 → 180 ms  | 0.003 → 0.003      | 32 → 32 ms      | 460 → 767 ms | 342 → 586 ms          |
| Money statement    | 420 → 164 ms  | 0.003 → 0.003      | 24 → 32 ms      | 455 → 431 ms | 358 → 76 ms           |
| Settings           | 424 → 148 ms  | 0.003 → 0.003      | 40 → 48 ms      | 473 → 574 ms | 76 → 102 ms           |
| Field home (phone) | 108 → 152 ms  | 0 → 0              | 32 → 24 ms      | 157 → 420 ms | 325 → 321 ms          |

### What the numbers say

1. **Trust the 4G table, not the fast one.** The same unchanged code measured twice on the fast
   network differed by up to 300 ms (Home first content 232 ms, then 504 ms); on 4G the two
   repeats agreed within 20 ms.
2. **In-app clicks got faster where a screen now has its own loading shape**: on 4G, Orders board
   488 → 225 ms and Money statement 491 → 214 ms to a ready screen.
3. **First content on a first visit is now steady**: about 580 to 600 ms on 4G for every key
   screen. Against main that is 40 to 50 ms later on Home, Orders board, Leads, Money statement
   and Field home, but 276 ms earlier on Customers and 316 ms earlier on Settings. Before the fix it swung between about 550
   and 900 ms by chance: the frame shown while the menu loads had no words or pictures, and React
   holds each streamed reveal until at least 300 ms after the first paint, so it depended on
   whether the menu's data beat that first paint. Timeline notes from two runs of the same code
   (49887622840, 49891055432) showed different screens flipping, which ruled out the new loading
   files. The frame now shows the product mark and name where the real menu shows them (DL-4902).
4. **Customers' full load on 4G reads 898 → 3,354 ms, but the old figure was wrong**: the old list
   showed the word "Loading" as text, which the measure counted as content. The list is read in
   the browser after the page's code arrives; reading the first page on the server would cut it.
   Done on 27 Dec 2026 (DL-5744).
5. **Layout shift is unchanged**: Home 0.101 (just over the 0.1 goal) and Orders board 0.082 on a
   first visit, from panels arriving after the first paint. Open item.
6. **Tap to response stays under 100 ms everywhere** (16 to 64 ms), as section 25.4 asks; the busy
   buttons now also show their state within that time.
7. Settings' full load on 4G (about 2.6 s) is the slowest key screen before and after. Open item.
8. **Full load on 4G is 50 to 75 ms later** on Home, Orders board, Leads, Money statement and Field
   home (for example Home 845 → 909 ms). Likely the extra code of the busy buttons and floating
   messages; not yet proven. Open item.

## Customers, Settings and Home with a large company (27 Dec 2026)

Measured alone on one computer with 2,500 customers and 100,000 orders of made-up data. "Ready" is
when the page shows its real content. Before and after ran side by side, because the same computer
is up to half as fast again at another moment.

| Measure                                  | Limit    | Before   | After    |
| ---------------------------------------- | -------- | -------- | -------- |
| Home, server time, middle                | 200 ms   | 275 ms   | 176 ms   |
| Home, server time, slowest twentieth     | 500 ms   | 360 ms   | 222 ms   |
| Customers, list ready, slow 4G           | none set | 3,266 ms | 1,092 ms |
| Customers, list ready, fast line         | none set | 852 ms   | 448 ms   |
| Settings opened by its address, slow 4G  | none set | 2,749 ms | 1,249 ms |
| Largest content, worst of three, slow 4G | 2.5 s    | 1.64 s   | 1.68 s   |
| Layout shift, all three                  | 0.1      | 0.02     | 0.02     |
| Tap to response, slowest, fast line      | 100 ms   | 72 ms    | 80 ms    |

First sign after a click on the left menu (limit 100 ms), slow 4G, middle of six clicks, DL-5753:

| Click on  | Before | After |
| --------- | ------ | ----- |
| Customers | 225 ms | 8 ms  |
| Settings  | 198 ms | 8 ms  |
| Home      | 37 ms  | 6 ms  |

Trips to the database for a full load (limit 20), DL-5752:

| Page                                        | Before | After |
| ------------------------------------------- | ------ | ----- |
| Home                                        | 37     | 7     |
| Order list                                  | 24     | 13    |
| Customers                                   | 22     | 11    |
| Reports                                     | 19     | 8     |
| One order (20 parts, each with its own ask) | 45     | 35    |
| A new order                                 | 32     | 22    |
| Office pages within the limit, of 108       | -      | 104   |

Still over it: one order, delivery batches (26: one ask for each order), a new order, one customer (21).

Code per page (limit 200 KB, `npm run build`, then `node scripts/check-bundle-size.mjs`). First DL-5750 and
DL-5751, then DL-6240:

| Page                     | 26 Dec | DL-5751 | DL-6240 |
| ------------------------ | ------ | ------- | ------- |
| Home                     | 351 KB | 212 KB  | 190 KB  |
| Field staff's own home   | 323 KB | 205 KB  | 178 KB  |
| New order (the heaviest) | 371 KB | 275 KB  | 199 KB  |
| One order                | 397 KB | 318 KB  | 196 KB  |
| One customer             | -      | 276 KB  | 194 KB  |
| The page in the middle   | 340 KB | 200 KB  | 181 KB  |
| Pages under the limit    | 0      | 52      | 164     |

The limit counts the first download. Nothing was taken out of the product: what comes later comes by itself
right after the page, so a page that is left open has fetched about as much as before.

When the page answers a press (slow 4G, a phone four times slower than the computer, middle of three to five
first visits, demo data), DL-6240:

| Page         | Before   | After    |
| ------------ | -------- | -------- |
| Home         | 2,894 ms | 2,885 ms |
| Orders       | 2,889 ms | 2,503 ms |
| One order    | 3,769 ms | 3,401 ms |
| New order    | 3,227 ms | 2,858 ms |
| New lead     | 2,982 ms | 2,565 ms |
| One customer | 3,561 ms | 3,154 ms |

The first words (about 830 ms) and the largest content did not change, except for one customer, whose details
are read by the page itself: 3,560 to 3,144 ms.
