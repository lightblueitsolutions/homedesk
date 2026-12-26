"use client";

import { useCallback, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { readOrSay } from "./no-connection";
import { toast } from "./toast";

/**
 * What a list was asked for (its filters, its month, its location) next to what it shows, for a page
 * that keeps its own copy of the list (DL-6225). The two always belong together:
 *  - only the answer to the newest choice lands, however late an older one comes;
 *  - when a choice could not be read, the choice of what is shown comes back, and the page says why;
 *  - `now()` is the choice of this moment, for whoever reads again later (a form that was closed
 *    without an answer, a connection that came back).
 */
export function useChoice<C>(initial: C): {
  choice: C;
  now: () => C;
  read: <T>(next: C, load: () => Promise<T | null>) => Promise<T | null>;
} {
  const [choice, setChoice] = useState(initial);
  const it = useRef({ ticket: 0, shown: initial, wanted: initial });
  const now = useCallback(() => it.current.wanted, []);
  const read = useCallback(async <T>(next: C, load: () => Promise<T | null>): Promise<T | null> => {
    const ticket = ++it.current.ticket;
    it.current.wanted = next;
    setChoice(next);
    let isLost = false;
    const got = await readOrSay(
      load().catch((failure: unknown) => {
        isLost = true;
        throw failure;
      }),
    );
    if (ticket !== it.current.ticket) return null;
    if (got === null) {
      if (!isLost) toast.error(t("core.errors.failed"));
      it.current.wanted = it.current.shown;
      setChoice(it.current.shown);
      return null;
    }
    it.current.shown = next;
    return got;
  }, []);
  return { choice, now, read };
}
