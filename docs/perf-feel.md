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
- **After**: all twelve area pull requests together (run 49886078764).
- **First content**: first text or picture painted (browser first-contentful-paint).
- **Layout shift**: CLS while the page loads; the goal is 0.1 or less.
- **Tap to response**: the browser's own measure of a click to the next paint (Event Timing).
- **Full load**: the real content on screen with no loading blocks left.
- **In-app click to ready**: a menu click inside the app until the new screen is ready.

### Throttled 4G (before → after)

| Screen             | First content | Layout shift (CLS) | Tap to response | Full load      | In-app click to ready |
| ------------------ | ------------- | ------------------ | --------------- | -------------- | --------------------- |
| Home               | 552 → 908 ms  | 0.002 → 0.002      | 32 → 24 ms      | 845 → 928 ms   | 328 → 322 ms          |
| Orders board       | 552 → 892 ms  | 0.001 → 0.001      | 48 → 64 ms      | 833 → 915 ms   | 488 → 216 ms          |
| Leads              | 552 → 892 ms  | 0.001 → 0.001      | 56 → 48 ms      | 840 → 921 ms   | 196 → 199 ms          |
| Customers          | 868 → 888 ms  | 0.001 → 0.032      | 40 → 40 ms      | 898 → 3335 ms  | 487 → 877 ms          |
| Money statement    | 556 → 888 ms  | 0 → 0              | 24 → 24 ms      | 831 → 916 ms   | 491 → 205 ms          |
| Settings           | 628 → 644 ms  | 0.003 → 0.003      | 32 → 32 ms      | 2599 → 2680 ms | 213 → 230 ms          |
| Field home (phone) | 524 → 548 ms  | 0.007 → 0.007      | 16 → 24 ms      | 821 → 826 ms   | 327 → 326 ms          |

### Fast network (before → after)

| Screen             | First content | Layout shift (CLS) | Tap to response | Full load    | In-app click to ready |
| ------------------ | ------------- | ------------------ | --------------- | ------------ | --------------------- |
| Home               | 232 → 516 ms  | 0.101 → 0.101      | 32 → 40 ms      | 443 → 536 ms | 331 → 333 ms          |
| Orders board       | 176 → 440 ms  | 0.082 → 0.082      | 32 → 32 ms      | 416 → 485 ms | 323 → 327 ms          |
| Leads              | 184 → 456 ms  | 0.042 → 0.042      | 32 → 32 ms      | 385 → 505 ms | 105 → 350 ms          |
| Customers          | 416 → 452 ms  | 0.003 → 0.003      | 32 → 24 ms      | 460 → 768 ms | 342 → 579 ms          |
| Money statement    | 420 → 464 ms  | 0.003 → 0.003      | 24 → 32 ms      | 455 → 509 ms | 358 → 68 ms           |
| Settings           | 424 → 452 ms  | 0.003 → 0.003      | 40 → 40 ms      | 473 → 535 ms | 76 → 100 ms           |
| Field home (phone) | 108 → 128 ms  | 0 → 0              | 32 → 24 ms      | 157 → 379 ms | 325 → 324 ms          |

### What the numbers say

1. **Trust the 4G table, not the fast one.** The same unchanged code measured twice on the fast
   network differed by up to 300 ms (Home first content 232 ms, then 504 ms); on 4G the two
   repeats agreed within 20 ms.
2. **In-app clicks got faster where a screen now has its own loading shape**: on 4G, Orders board
   488 → 216 ms and Money statement 491 → 205 ms to a ready screen.
3. **A first visit with an empty browser got slower on 4G** on Home, Orders board, Leads and Money
   statement: first content about 550 → 890 ms (full load +80 ms). A test run without the new
   per-route loading files (run 49887622840) put it back to about 570 ms, so those files cause it.
   Likely cause (not yet proven): grey blocks are not "content" to the browser, and the early paint of the menu text is held back. Open item: fix before these pull requests land (keep the shapes for in-app clicks,
   restore the early paint on a first visit).
4. **Customers' full load on 4G reads 898 → 3,335 ms, but the old figure was wrong**: the old list
   showed the word "Loading" as text, which the measure counted as content. The list is read in
   the browser after the page's code arrives; reading the first page on the server would cut it.
   Open item.
5. **Layout shift is unchanged**: Home 0.101 (just over the 0.1 goal) and Orders board 0.082 on a
   first visit, from panels arriving after the first paint. Open item.
6. **Tap to response stays under 100 ms everywhere** (16 to 64 ms), as section 25.4 asks; the busy
   buttons now also show their state within that time.
7. Settings' full load on 4G (about 2.6 s) is the slowest key screen before and after. Open item.
