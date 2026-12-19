"use client";

import { useRouter } from "next/navigation";
import { useCallback, useTransition } from "react";

/**
 * For filters, tabs, sorting and pickers that live in the page address (standard 8.1 section
 * 25.6). Moves to the new address inside a transition and without scrolling to the top, so:
 * - the page keeps its scroll position and the boxes outside the changed part keep what was typed;
 * - the old content stays on screen (show it dimmed with `pending`) until the new one is ready,
 *   instead of a blank page or a loading screen.
 *
 *   const [pending, navigate] = useSoftNavigate();
 *   <Select onChange={(e) => navigate(`/list?status=${e.target.value}`)} />
 *   <div className="hd-live" data-refreshing={pending ? "true" : undefined}>…</div>
 */
export function useSoftNavigate(): [pending: boolean, navigate: (href: string) => void] {
  const router = useRouter();
  const [pending, start] = useTransition();
  const navigate = useCallback(
    (href: string) => start(() => router.push(href, { scroll: false })),
    [router],
  );
  return [pending, navigate];
}
