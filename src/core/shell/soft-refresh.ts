"use client";

import { useEffect } from "react";

/** Sent by the top-bar Refresh button (standard 6.1 section 9.5). */
export const SOFT_REFRESH_EVENT = "hd:refresh";

/** Asks every live screen part to read its data again, with no page reload. */
export function announceSoftRefresh(): void {
  window.dispatchEvent(new Event(SOFT_REFRESH_EVENT));
}

/**
 * A screen part that keeps its own live data (a board, the bell) re-reads it when the person taps
 * Refresh. The page around it is read again by the router at the same time, so typed input, open
 * panels and the scroll position stay.
 */
export function useSoftRefresh(reload: () => void): void {
  useEffect(() => {
    window.addEventListener(SOFT_REFRESH_EVENT, reload);
    return () => window.removeEventListener(SOFT_REFRESH_EVENT, reload);
  }, [reload]);
}
