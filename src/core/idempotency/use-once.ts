"use client";
import { useCallback, useRef } from "react";
import { newRequestKey } from "./key";
import { answered, fingerprint, mayHaveArrived } from "./keyed";

/**
 * For a save that takes its one-time key inside its values (`{ …, requestKey }`): the key belongs to
 * exactly these values and stays while no answer came back. The same press again saves once; changed
 * values are a new save with a key of their own, never the old answer again (DL-6225). Once one of
 * them is saved the earlier tries are over: the first values again are a new wish, not that old press.
 */
export function useOnce() {
  const kept = useRef(new Map<string, string>());
  return useCallback(
    async <I extends object, R extends { ok: boolean }>(
      save: (input: I & { requestKey: string }) => Promise<R>,
      input: I,
    ): Promise<R> => {
      const print = fingerprint([input]);
      const requestKey = kept.current.get(print) ?? newRequestKey();
      kept.current.set(print, requestKey);
      const r = await answered(() => save({ ...input, requestKey }));
      if (r.ok) kept.current.clear();
      else if (!mayHaveArrived(r)) kept.current.delete(print);
      return r;
    },
    [],
  );
}
