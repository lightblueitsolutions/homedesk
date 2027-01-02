"use client";
import { partKeyOf } from "@/core/idempotency/key";
import type { WithKey } from "@/core/idempotency/keyed";

import {
  metaOf,
  uploadDirect,
  type FileMeta,
  type TicketResult,
} from "@/modules/jobs/direct-upload";
import {
  KEEP_AND_STOP,
  keepsChange,
  syncBody,
  type OfflinePack,
  type OutcomeKind,
  type QueueItem,
  type SyncResult,
} from "./model";
import {
  countTry,
  listQueue,
  loadPack,
  markStopped,
  markWaiting,
  savePack,
  settle,
  wipe,
} from "./store";

// Sending the queue and refreshing the saved jobs (Phase 3 section 15). One sender at a time per
// phone (a browser lock), changes strictly in the order they were made, and a lost connection
// simply stops the run: everything not yet answered stays queued and is sent next time. A photo
// whose sending broke off stays too, and its order is not completed before it has arrived (DL-6217);
// what does not depend on it, such as a payment, goes on.

/** Cache Storage name of the offline screen and its scripts (no personal data in it). */
export const SHELL_CACHE = "homedesk-offline-shell";
/** The app's own versioned scripts, styles and fonts kept for it (no personal data either). */
export const STATIC_CACHE = "homedesk-offline-static";

export interface PhotoSender {
  prepare: WithKey<(meta: FileMeta) => Promise<TicketResult>>;
  abandon: WithKey<(attachmentId: string) => Promise<unknown>>;
}

export type FlushSummary = {
  sent: number;
  conflicts: number;
  refused: number;
  left: number;
  stoppedBy: string | null;
};

const online = () => typeof navigator === "undefined" || navigator.onLine !== false;

/** Runs `fn` while holding this phone's one sync lock (falls back to running it when unsupported). */
async function withLock<T>(fn: () => Promise<T>): Promise<T> {
  const locks =
    typeof navigator !== "undefined"
      ? (navigator as Navigator & { locks?: LockManager }).locks
      : undefined;
  if (!locks?.request) return fn();
  return (await locks.request("homedesk-offline-sync", () => fn())) as T;
}

/** Fetches the jobs to keep for offline use and saves them. Null when offline or refused. */
export async function refreshPack(): Promise<OfflinePack | null> {
  if (!online()) return null;
  try {
    const res = await fetch("/api/offline/pack", { cache: "no-store", credentials: "same-origin" });
    if (!res.ok) return null;
    const pack = (await res.json()) as OfflinePack;
    const before = await loadPack();
    // Someone else signed in on this phone: the earlier person's saved jobs go first.
    if (before && before.staff_id !== pack.staff_id) await wipe(false);
    if (!pack.enabled) {
      await wipe(false);
      await dropShell();
      return pack;
    }
    await savePack(pack);
    return { ...pack, savedAt: new Date().toISOString() };
  } catch {
    return null;
  }
}

/** Registers the page script and asks it to keep the offline screen for use without a connection. */
export async function warmShell(): Promise<void> {
  try {
    if (!("serviceWorker" in navigator)) return;
    const reg = await navigator.serviceWorker.register("/sw.js", { scope: "/" });
    const worker = reg.active ?? (await navigator.serviceWorker.ready).active;
    worker?.postMessage({ type: "homedesk-offline-warm" });
  } catch {
    /* page scripts blocked: offline screen not kept */
  }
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
 * "again": it stays and is tried next time. "stop": the person must sign in again (or offline mode
 * is off, or the company is read-only), so it stays too. Only "refused" takes the picture off the phone.
 */
type PhotoAnswer = { as: "ok" | "again" | "refused" } | { as: "stop"; key: string };

async function sendPhoto(item: QueueItem, photos: PhotoSender): Promise<PhotoAnswer> {
  if (!item.photo || !(await isReadable(item.photo.blob))) return { as: "refused" };
  const file = new File([item.photo.blob], item.photo.name, { type: item.photo.type });
  try {
    const tries = item.tries ?? 0;
    const r = await uploadDirect(
      photos.prepare,
      photos.abandon,
      metaOf(item.jobId, file, "proof_of_delivery"),
      file,
      // The same record for every try, until the server clears it away: then a new one.
      { key: tries ? await partKeyOf(item.id, `try${tries}`) : item.id },
    );
    if (r.ok) return { as: "ok" };
    if (r.isLost) {
      if (item.status === "stopped") await markWaiting(item);
      return { as: "again" };
    }
    const stop = r.errors.find((e) => (KEEP_AND_STOP as readonly string[]).includes(e));
    if (stop) return { as: "stop", key: stop };
    // "Not allowed" is also what a sign-in that ended a moment ago gives: the next tries tell.
    if (!r.errors.some((e) => e === "failed" || e === "not_allowed")) return { as: "refused" };
    const since = item.firstTryAt ? Date.now() - Date.parse(item.firstTryAt) : 0;
    if (tries + 1 >= PHOTO_TRIES && since >= PHOTO_TRIES_MS) return { as: "refused" };
    await countTry(item);
    return { as: "again" };
  } catch {
    // The line dropped, or the phone had no room to write the try down. The next change in the
    // queue shows whether the line is really gone.
    return { as: "again" };
  }
}

/** A phone can lose a stored picture. Then the person must take a new one: waiting helps nobody. */
async function isReadable(blob: Blob): Promise<boolean> {
  try {
    await blob.slice(0, 1).arrayBuffer();
    return true;
  } catch {
    return false;
  }
}

/** So many times, over so long, the server may answer "not now" before a new photo is asked for. */
const PHOTO_TRIES = 5;
const PHOTO_TRIES_MS = 15 * 60_000;

const result = (
  item: QueueItem,
  outcome: OutcomeKind,
  key: string | null,
  conflict: boolean,
): SyncResult => ({
  id: item.id,
  ownerStaffId: item.ownerStaffId,
  jobNumber: item.jobNumber,
  kind: item.kind,
  outcome,
  key,
  conflict,
  at: item.at,
  sentAt: new Date().toISOString(),
  amount: item.payment?.amount,
  modeName: item.payment?.modeName,
});

/**
 * Sends this person's waiting changes, oldest first. Stops at the first lost connection, or at an
 * answer that means "keep it and try later" (offline mode switched off, signed out).
 */
export async function flush(
  owner: { staffId: string; tenantId: string },
  photos?: PhotoSender,
): Promise<FlushSummary> {
  return withLock(async () => {
    const sum: FlushSummary = { sent: 0, conflicts: 0, refused: 0, left: 0, stoppedBy: null };
    const mine = (await listQueue()).filter(
      (q) => q.ownerStaffId === owner.staffId && q.tenantId === owner.tenantId,
    );
    // Orders whose photo has not arrived yet: they are not completed before one has.
    const waiting = new Set<string>();
    const arrived = new Set<string>();
    let held = 0;
    for (let i = 0; i < mine.length; i++) {
      const item = mine[i]!;
      if (item.kind === "complete" && waiting.has(item.jobId) && !arrived.has(item.jobId)) {
        held += 1;
        continue;
      }
      if (!online()) {
        sum.stoppedBy = "offline";
        sum.left = mine.length - i;
        break;
      }
      if (item.kind === "photo") {
        const r: PhotoAnswer = photos ? await sendPhoto(item, photos) : { as: "again" };
        if (r.as === "stop") {
          await markStopped(item, r.key);
          sum.stoppedBy = r.key;
          sum.left = mine.length - i;
          break;
        }
        if (r.as === "again") {
          waiting.add(item.jobId);
          held += 1;
          continue;
        }
        await settle(
          item.seq!,
          result(
            item,
            r.as === "ok" ? "applied" : "refused",
            r.as === "ok" ? null : "photo_failed",
            false,
          ),
        );
        if (r.as === "ok") {
          arrived.add(item.jobId);
          sum.sent += 1;
        } else sum.refused += 1;
        continue;
      }
      const body = syncBody(item);
      if (!body) {
        await settle(item.seq!, result(item, "refused", "value_invalid", false));
        sum.refused += 1;
        continue;
      }
      let res: Response;
      try {
        res = await fetch("/api/offline/sync", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body),
          cache: "no-store",
          credentials: "same-origin",
        });
      } catch {
        sum.stoppedBy = "offline";
        sum.left = mine.length - i;
        break;
      }
      const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
      if (res.ok && typeof json.outcome === "string") {
        const outcome = json.outcome as OutcomeKind;
        const conflict = json.conflict === true;
        await settle(
          item.seq!,
          result(item, outcome, (json.key as string | null) ?? null, conflict),
        );
        if (outcome === "refused") sum.refused += 1;
        else sum.sent += 1;
        if (conflict) sum.conflicts += 1;
        continue;
      }
      const key = typeof json.error === "string" ? json.error : "failed";
      if (keepsChange(res.status, key)) {
        // Not a refusal of the change itself: keep it, stop, try again later.
        if ((KEEP_AND_STOP as readonly string[]).includes(key)) await markStopped(item, key);
        else if (res.status === 401 || res.status === 403) await markStopped(item, "forbidden");
        else if (item.status === "stopped") await markWaiting(item);
        sum.stoppedBy = key;
        sum.left = mine.length - i;
        break;
      }
      // A refusal with no record on the server (the job is gone, not this person's): kept on the
      // phone's list until the person clears it, so it is never silently lost.
      await settle(item.seq!, result(item, "refused", key, false));
      sum.refused += 1;
    }
    sum.left += held;
    if (held) sum.stoppedBy ??= "photo";
    return sum;
  });
}

/**
 * Does a photo this person took for this order still wait on this phone? Another person's photo
 * (shared phone, DL-1589) and one that cannot go because offline mode is off are not theirs to wait for.
 */
export async function photoWaits(jobId: string): Promise<boolean> {
  const pack = await loadPack();
  if (!pack?.enabled) return false;
  return (await queueOf(pack.staff_id, pack.tenant_id)).some(
    (q) => q.kind === "photo" && q.jobId === jobId,
  );
}

/** Sends what waits on this phone now (the order page does so before the finish step). */
export async function sendWaiting(photos: PhotoSender): Promise<FlushSummary | null> {
  const pack = await loadPack();
  if (!pack?.enabled) return null;
  return flush({ staffId: pack.staff_id, tenantId: pack.tenant_id }, photos);
}

/** The queued changes of one person (the offline screen and the field bar count them). */
export async function queueOf(staffId: string, tenantId: string): Promise<QueueItem[]> {
  return (await listQueue()).filter((q) => q.ownerStaffId === staffId && q.tenantId === tenantId);
}

/**
 * Before signing out: send what can be sent, then remove the saved jobs, the outcomes and the
 * offline screen from this phone. Changes that could not be sent stay, tagged with their owner
 * (DL-1579). Never throws and never takes more than about 8 seconds.
 */
export async function prepareSignOut(photos?: PhotoSender): Promise<void> {
  try {
    const pack = await loadPack();
    if (pack?.enabled) {
      await Promise.race([
        flush({ staffId: pack.staff_id, tenantId: pack.tenant_id }, photos),
        new Promise((r) => setTimeout(r, 8000)),
      ]);
    }
  } catch {
    /* sign out anyway */
  }
  await wipe(false);
  await dropShell();
}
