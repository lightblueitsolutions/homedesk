"use client";
import type { WithKey } from "@/core/idempotency/keyed";

import {
  metaOf,
  uploadDirect,
  type FileMeta,
  type TicketResult,
} from "@/modules/jobs/direct-upload";
import {
  KEEP_AND_STOP,
  syncBody,
  type OfflinePack,
  type OutcomeKind,
  type QueueItem,
  type SyncResult,
} from "./model";
import { listQueue, loadPack, markStopped, savePack, settle, wipe } from "./store";

// Sending the queue and refreshing the saved jobs (Phase 3 section 15). One sender at a time per
// phone (a browser lock), changes strictly in the order they were made, and a lost connection
// simply stops the run: everything not yet answered stays queued and is sent next time.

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

async function sendPhoto(
  item: QueueItem,
  photos: PhotoSender,
): Promise<"ok" | "network" | "refused"> {
  if (!item.photo) return "refused";
  if (!online()) return "network";
  const file = new File([item.photo.blob], item.photo.name, { type: item.photo.type });
  try {
    const r = await uploadDirect(
      photos.prepare,
      photos.abandon,
      metaOf(item.jobId, file, "proof_of_delivery"),
      file,
    );
    return r.ok ? "ok" : "refused";
  } catch {
    return "network";
  }
}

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
    for (let i = 0; i < mine.length; i++) {
      const item = mine[i]!;
      if (!online()) {
        sum.stoppedBy = "offline";
        sum.left = mine.length - i;
        break;
      }
      if (item.kind === "photo") {
        if (!photos) {
          sum.left = mine.length - i;
          break;
        }
        const r = await sendPhoto(item, photos);
        if (r === "network") {
          sum.stoppedBy = "offline";
          sum.left = mine.length - i;
          break;
        }
        await settle(
          item.seq!,
          result(
            item,
            r === "ok" ? "applied" : "refused",
            r === "ok" ? null : "photo_failed",
            false,
          ),
        );
        if (r === "ok") sum.sent += 1;
        else sum.refused += 1;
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
      if (
        res.status >= 500 ||
        res.status === 429 ||
        key === "failed" ||
        (KEEP_AND_STOP as readonly string[]).includes(key)
      ) {
        // Not a refusal of the change itself: keep it, stop, try again later.
        if ((KEEP_AND_STOP as readonly string[]).includes(key)) await markStopped(item, key);
        sum.stoppedBy = key;
        sum.left = mine.length - i;
        break;
      }
      // A refusal with no record on the server (the job is gone, not this person's): kept on the
      // phone's list until the person clears it, so it is never silently lost.
      await settle(item.seq!, result(item, "refused", key, false));
      sum.refused += 1;
    }
    return sum;
  });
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
