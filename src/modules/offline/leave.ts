import type { SyncResult } from "./model";

// What must leave this phone with the person, apart from the rest of the offline code: that comes after
// the page (DL-6240), and leaving may not wait for it.

/** The phone's offline store, see store.ts. */
export const DB_NAME = "homedesk-offline";
/** Cache Storage name of the offline screen and its scripts (no personal data in it). */
export const SHELL_CACHE = "homedesk-offline-shell";
/** The app's own versioned scripts, styles and fonts kept for it (no personal data either). */
export const STATIC_CACHE = "homedesk-offline-static";

/**
 * A payment the server refused without keeping any record of it (no receipt, no review row): the
 * phone is the only place it is seen, so it survives sign-out until its owner clears it (DL-1585).
 */
export function keepThroughSignOut(r: SyncResult): boolean {
  return r.kind === "payment" && r.outcome === "refused" && !r.conflict;
}

export async function dropShell(): Promise<void> {
  try {
    if (typeof caches !== "undefined") {
      await caches.delete(SHELL_CACHE);
      await caches.delete(STATIC_CACHE);
    }
  } catch {
    /* nothing kept */
  }
}

/**
 * Takes the saved orders, the outcomes and the offline screen off this phone without the rest of the
 * offline code, for the one case that it did not come in time. Changes that wait to be sent stay, and
 * so does a refused payment nobody else has a record of: the same as wipe() in store.ts (DL-1579).
 */
export async function dropSavedOrders(): Promise<void> {
  await dropRows();
  await dropShell();
}

function dropRows(): Promise<void> {
  return new Promise((done) => {
    if (typeof indexedDB === "undefined") return done();
    const req = indexedDB.open(DB_NAME);
    // Nothing was ever saved here: the store is not made now.
    req.onupgradeneeded = () => req.transaction?.abort();
    req.onerror = () => done();
    req.onsuccess = () => {
      const db = req.result;
      const end = () => {
        db.close();
        done();
      };
      const names = ["meta", "results"].filter((n) => db.objectStoreNames.contains(n));
      if (!names.length) return end();
      const tx = db.transaction(names, "readwrite");
      tx.oncomplete = end;
      tx.onabort = end;
      if (names.includes("meta")) tx.objectStore("meta").clear();
      if (!names.includes("results")) return;
      const results = tx.objectStore("results");
      const all = results.getAll();
      all.onsuccess = () => {
        for (const r of all.result as SyncResult[])
          if (!keepThroughSignOut(r)) results.delete(r.id);
      };
    };
  });
}
