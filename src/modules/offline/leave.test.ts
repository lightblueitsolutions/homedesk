import { afterEach, describe, expect, it, vi } from "vitest";
import { DB_NAME, dropSavedOrders } from "./leave";

type Fired = (() => void) | null;

/** As much of the browser's store as the function uses. */
function fakeStore(names: string[] | null, outcomes: object[] = []) {
  const emptied: string[] = [];
  const deleted: string[] = [];
  const close = vi.fn();
  const abort = vi.fn();
  const open = vi.fn<(name: string) => unknown>(() => {
    const req: Record<string, unknown> & {
      onsuccess: Fired;
      onerror: Fired;
      onupgradeneeded: Fired;
    } = { onsuccess: null, onerror: null, onupgradeneeded: null, transaction: { abort } };
    req.result = {
      close,
      objectStoreNames: { contains: (n: string) => (names ?? []).includes(n) },
      transaction: () => {
        const tx = {
          oncomplete: null as Fired,
          onabort: null as Fired,
          objectStore: (n: string) => ({
            clear: () => void emptied.push(n),
            delete: (id: string) => void deleted.push(id),
            getAll: () => {
              const all = { result: outcomes, onsuccess: null as Fired };
              queueMicrotask(() => all.onsuccess?.());
              return all;
            },
          }),
        };
        setTimeout(() => tx.oncomplete?.());
        return tx;
      },
    };
    queueMicrotask(() => {
      if (names) return req.onsuccess?.();
      // A store that is not there would be made now; stopping that is answered as an error.
      req.onupgradeneeded?.();
      req.onerror?.();
    });
    return req;
  });
  vi.stubGlobal("indexedDB", { open });
  return { open, emptied, deleted, close, abort };
}

afterEach(() => vi.unstubAllGlobals());

describe("leaving the phone when the offline code could not be fetched (DL-6240)", () => {
  it("takes the saved orders away and leaves the changes that wait to be sent", async () => {
    const store = fakeStore(["meta", "queue", "results"]);
    await dropSavedOrders();
    expect(store.open).toHaveBeenCalledWith(DB_NAME);
    expect(store.emptied).toEqual(["meta"]);
    expect(store.close).toHaveBeenCalledTimes(1);
  });

  it("takes the outcomes away, but not a refused payment that only this phone knows", async () => {
    const store = fakeStore(
      ["meta", "queue", "results"],
      [
        { id: "a", kind: "start", outcome: "applied" },
        { id: "b", kind: "payment", outcome: "refused" },
        { id: "c", kind: "payment", outcome: "refused", conflict: true },
      ],
    );
    await dropSavedOrders();
    expect(store.deleted).toEqual(["a", "c"]);
  });

  it("makes no store where there was none", async () => {
    const store = fakeStore(null);
    await dropSavedOrders();
    expect(store.abort).toHaveBeenCalledTimes(1);
    expect(store.emptied).toEqual([]);
  });

  it("is done at once in a browser without a store", async () => {
    vi.stubGlobal("indexedDB", undefined);
    await expect(dropSavedOrders()).resolves.toBeUndefined();
  });
});
