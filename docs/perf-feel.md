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

To be filled in: first visible content, layout shift (CLS), tap-to-response and full load for the key
screens, before and after, on throttled 4G and on fast Wi-Fi.
