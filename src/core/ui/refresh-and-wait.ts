"use client";

import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState, useTransition } from "react";

/**
 * Re-reads the page's server data after a save, and resolves only once the new data is on
 * screen (standard 8.1 section 25.4). Give it to an ActionButton's `onAction`, and the button
 * keeps its spinner until the page shows the result, instead of going back to normal while the
 * old data is still showing.
 *
 *   const [refreshing, refreshAndWait] = useRefreshAndWait();
 *   <ActionButton onAction={async () => { await save(); await refreshAndWait(); }}>
 *
 * How: a counter is raised in the same transition as the router's refresh, so React shows the
 * new counter in the same commit as the new page data; the promise resolves when that commit
 * is on screen.
 */
export function useRefreshAndWait(): [refreshing: boolean, refreshAndWait: () => Promise<void>] {
  const router = useRouter();
  const [refreshing, start] = useTransition();
  const [shown, setShown] = useState(0);
  const asked = useRef(0);
  const waiting = useRef(new Map<number, () => void>());

  useEffect(() => {
    for (const [n, resolve] of waiting.current) {
      if (n <= shown) {
        waiting.current.delete(n);
        resolve();
      }
    }
  }, [shown]);

  const refreshAndWait = useCallback(
    () =>
      new Promise<void>((resolve) => {
        const n = ++asked.current;
        let settled = false;
        const finish = () => {
          if (!settled) {
            settled = true;
            waiting.current.delete(n);
            resolve();
          }
        };
        waiting.current.set(n, finish);
        // Never wait for ever: a refresh that never reports back lets the button go after 10 s.
        window.setTimeout(finish, 10_000);
        start(() => {
          setShown(n);
          router.refresh();
        });
      }),
    [router],
  );

  return [refreshing, refreshAndWait];
}
