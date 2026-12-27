"use client";

import { keepThroughSignOut, type OfflinePack, type QueueItem, type SyncResult } from "./model";

// The phone's offline store (IndexedDB, in this browser only). Three parts:
//   pack     the jobs saved for offline use (names, numbers, addresses): wiped at every sign-out
//            and whenever someone else signs in;
//   queue    changes waiting to be sent, in order, each tagged with the person who made it;
//   results  what happened to sent changes, shown to the person until they clear them.
// It survives a refresh and a closed tab; it never leaves the phone except through the sync door.

const DB_NAME = "homedesk-offline";
const DB_VERSION = 1;

function open(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    if (typeof indexedDB === "undefined") return reject(new Error("no_indexeddb"));
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains("meta")) db.createObjectStore("meta");
      if (!db.objectStoreNames.contains("queue"))
        db.createObjectStore("queue", { keyPath: "seq", autoIncrement: true });
      if (!db.objectStoreNames.contains("results"))
        db.createObjectStore("results", { keyPath: "id" });
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

async function run<T>(
  stores: string[],
  mode: IDBTransactionMode,
  fn: (tx: IDBTransaction) => IDBRequest<T> | void,
): Promise<T | undefined> {
  const db = await open();
  try {
    return await new Promise<T | undefined>((resolve, reject) => {
      const tx = db.transaction(stores, mode);
      let out: T | undefined;
      const req = fn(tx);
      if (req) req.onsuccess = () => (out = req.result);
      tx.oncomplete = () => resolve(out);
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error ?? new Error("aborted"));
    });
  } finally {
    db.close();
  }
}

export async function savePack(pack: OfflinePack): Promise<void> {
  await run(["meta"], "readwrite", (tx) =>
    tx.objectStore("meta").put({ ...pack, savedAt: new Date().toISOString() }, "pack"),
  );
}

export async function loadPack(): Promise<OfflinePack | null> {
  try {
    return ((await run<OfflinePack>(["meta"], "readonly", (tx) =>
      tx.objectStore("meta").get("pack"),
    )) ?? null) as OfflinePack | null;
  } catch {
    return null;
  }
}

/** Adds a change at the end of the queue. */
export async function enqueue(item: QueueItem): Promise<void> {
  const { seq: _seq, ...rest } = item;
  void _seq;
  await run(["queue"], "readwrite", (tx) =>
    tx.objectStore("queue").add({ ...rest, status: "waiting" }),
  );
}

/** Every queued change, in the order it was made. */
export async function listQueue(): Promise<QueueItem[]> {
  try {
    return ((await run<QueueItem[]>(["queue"], "readonly", (tx) =>
      tx.objectStore("queue").getAll(),
    )) ?? []) as QueueItem[];
  } catch {
    return [];
  }
}

/** A sent change leaves the queue and its outcome is kept, in one step (never one without the other). */
export async function settle(seq: number, result: SyncResult): Promise<void> {
  await run(["queue", "results"], "readwrite", (tx) => {
    tx.objectStore("queue").delete(seq);
    tx.objectStore("results").put(result);
  });
}

/** A change sent outside the door (a photo) leaves the queue. */
export async function dropQueued(seq: number): Promise<void> {
  await run(["queue"], "readwrite", (tx) => tx.objectStore("queue").delete(seq));
}

/** The server could not take this photo just now: it stays, and the next try is counted. */
export async function countTry(item: QueueItem): Promise<void> {
  await run(["queue"], "readwrite", (tx) =>
    tx.objectStore("queue").put({
      ...item,
      tries: (item.tries ?? 0) + 1,
      firstTryAt: item.firstTryAt ?? new Date().toISOString(),
      status: "waiting",
    }),
  );
}

export async function markStopped(item: QueueItem, key: string): Promise<void> {
  await run(["queue"], "readwrite", (tx) =>
    tx.objectStore("queue").put({ ...item, status: "stopped", stopKey: key }),
  );
}

/** What held this change back is over (another reason, or none): the old reason no longer shows. */
export async function markWaiting(item: QueueItem): Promise<void> {
  await run(["queue"], "readwrite", (tx) =>
    tx.objectStore("queue").put({ ...item, status: "waiting", stopKey: undefined }),
  );
}

export async function listResults(): Promise<SyncResult[]> {
  try {
    const all = ((await run<SyncResult[]>(["results"], "readonly", (tx) =>
      tx.objectStore("results").getAll(),
    )) ?? []) as SyncResult[];
    return all.sort((a, b) => a.sentAt.localeCompare(b.sentAt));
  } catch {
    return [];
  }
}

/** The person clears what they have read. */
export async function clearResults(ownerStaffId: string): Promise<void> {
  const all = await listResults();
  await run(["results"], "readwrite", (tx) => {
    for (const r of all)
      if (r.ownerStaffId === ownerStaffId) tx.objectStore("results").delete(r.id);
  });
}

/**
 * Sign-out and a new person: the saved jobs and the outcomes are removed. Changes not yet sent
 * stay (they may be money the person took), hidden and tagged with their owner, and go out only
 * when that same person signs in again (DL-1579). So does a refused payment the server has no
 * record of (DL-1585): it is shown again to its owner until they clear it. `everything` also
 * removes those.
 */
export async function wipe(everything = false): Promise<void> {
  try {
    const keep = everything ? [] : (await listResults()).filter(keepThroughSignOut);
    await run(["meta", "results", "queue"], "readwrite", (tx) => {
      tx.objectStore("meta").clear();
      tx.objectStore("results").clear();
      // Money the server holds no record of stays, tagged with its owner, until they clear it.
      for (const r of keep) tx.objectStore("results").put(r);
      if (everything) tx.objectStore("queue").clear();
    });
  } catch {
    /* no store on this phone */
  }
}
