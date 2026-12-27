"use client";
import { useEffect, useState } from "react";

/** When the page stands and the line is free again. */
const AFTER_MS = 1_200;

/**
 * A part of the page whose code comes after the page itself, so that it does not hold the page up:
 * a window that opens on a press, for example (DL-5751). It is fetched by itself a moment after the
 * page stands, or at once when it is wanted. `load` stays the same function: keep it outside the
 * component. Without a connection `failed` says so, and wanting it again tries again.
 */
export function useLater<T>(load: () => Promise<T>, wanted: boolean) {
  const [part, setPart] = useState<{ value: T } | null>(null);
  const [failed, setFailed] = useState(false);
  const here = part !== null;
  useEffect(() => {
    if (here) return;
    let on = true;
    const get = () =>
      load().then(
        (value) => on && setPart({ value }),
        () => on && setFailed(true),
      );
    const timer = window.setTimeout(
      () => {
        setFailed(false);
        void get();
      },
      wanted ? 0 : AFTER_MS,
    );
    return () => {
      on = false;
      window.clearTimeout(timer);
    };
  }, [load, wanted, here]);
  return { part: part?.value ?? null, failed };
}
