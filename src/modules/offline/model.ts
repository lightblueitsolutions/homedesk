// Offline mode for the field screens (Phase 3 section 15; DL-1570 to DL-1589). Pure pieces only:
// shapes, checks and wording keys, shared by the phone (queue, offline screen) and the server
// route. Every rule is checked again by the database when a change arrives.

import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import { dayIn } from "@/core/regional/days";
import type { RegionalSettings } from "@/core/regional/formats";

/** What a change may be, offline. Nothing else is ever queued (section 15 "Not allowed offline"). */
export const OFFLINE_KINDS = ["start", "complete", "note", "payment", "photo"] as const;
export type OfflineKind = (typeof OFFLINE_KINDS)[number];
/** Kinds the database door takes; photos go through the normal upload path when online. */
export const SYNC_KINDS = ["start", "complete", "note", "payment"] as const;
export type SyncKind = (typeof SYNC_KINDS)[number];

/** One change kept on the phone until it is sent. */
export interface QueueItem {
  /** Order on this phone (IndexedDB key, rising). */
  seq?: number;
  /** The phone's own id for the change: a resend is recognised by it; a payment's one-time key. */
  id: string;
  /** The person who made it; another person signed in on the phone never sends it. */
  ownerStaffId: string;
  tenantId: string;
  kind: OfflineKind;
  jobId: string;
  jobNumber: string;
  /** When the person made the change (ISO). */
  at: string;
  /** What the phone last saw (for the latest-wins rule). */
  baseStageChangedAt?: string | null;
  baseNote?: string | null;
  proofNote?: string | null;
  note?: string | null;
  payment?: {
    kind: "advance" | "final";
    amount: string;
    modeId: string;
    modeName: string;
    reference: string | null;
  };
  photo?: { blob: Blob; name: string; type: string };
  /** How often the server could not take the photo just then (a lost connection does not count). */
  tries?: number;
  /** When the first of these tries was. */
  firstTryAt?: string;
  /** Sending failed for a reason that is not the connection; kept until the person clears it. */
  status?: "waiting" | "stopped";
  /** Last refusal key while stopped. */
  stopKey?: string;
}

/** What happened to a change the server answered. */
export type OutcomeKind = "applied" | "overwritten" | "refused";

export interface SyncResult {
  id: string;
  ownerStaffId: string;
  jobNumber: string;
  kind: OfflineKind;
  outcome: OutcomeKind;
  key: string | null;
  /** The change was kept in the conflict log for the branch manager. */
  conflict: boolean;
  at: string;
  sentAt: string;
  amount?: string;
  modeName?: string;
}

/** What the phone keeps to work offline (from the database's field_offline_pack). */
export interface OfflineJob {
  job: {
    id: string;
    job_number: string;
    workspace: { name: string; type: "product_delivery" | "service"; proof_of_delivery: string };
    branch: { trade_name: string; phone: string | null } | null;
    stage: { name: string; tag: string; colour: string } | null;
    is_open: boolean;
    requested_on: string;
    requested_window: string | null;
    needs_text: string;
    proof_note: string | null;
    entered_at: string;
    stage_changed_at: string;
    customer: { name: string; mobile: string | null } | null;
    address: {
      address_text: string;
      landmark: string | null;
      pin_code: string | null;
      map_link: string | null;
      latitude: number | null;
      longitude: number | null;
    } | null;
    location_link: string | null;
    can: { start: boolean; complete: boolean; add_proof: boolean };
    completion_blockers: string[];
  };
  money: {
    balance_due: number | string;
    has_invoice: boolean;
    can_record: boolean;
    can_final: boolean;
    can_advance: boolean;
    external_driver: boolean;
  } | null;
}

export interface OfflinePack {
  enabled: boolean;
  staff_id: string;
  tenant_id: string;
  server_time?: string;
  time_zone?: string;
  currency?: string;
  /** How the company writes dates, times and amounts (added by the app's own route). */
  formats?: RegionalSettings;
  country_code?: string;
  modes?: Array<{ id: string; name: string; is_cash_like: boolean }>;
  jobs?: OfflineJob[];
  /** When the phone saved it (its own clock). */
  savedAt?: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/** A new change id (a random v4 id from the browser). */
export function newChangeId(): string {
  return crypto.randomUUID();
}

/** An amount as the money rules take it: digits, at most two decimals, above zero. */
export function cleanAmount(v: string): string | null {
  const s = v.trim().replace(/,/g, "");
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) || Number(s) <= 0) return null;
  return s;
}

/** The formats saved with the jobs. A pack saved before they were added has only the time zone. */
export const packFormats = (pack: OfflinePack | null | undefined): RegionalSettings =>
  pack?.formats ?? {
    ...FALLBACK_REGIONAL,
    timeZone: pack?.time_zone ?? FALLBACK_REGIONAL.timeZone,
    currencyCode: pack?.currency ?? FALLBACK_REGIONAL.currencyCode,
  };

/** Hours after which the saved jobs are shown as out of date (DL-1577). */
export const STALE_AFTER_HOURS = 12;

/** The saved jobs are out of date: older than 12 hours, or from another day in the company's zone. */
export function isStale(savedAt: string | undefined, now: Date, timeZone: string): boolean {
  if (!savedAt) return true;
  const saved = new Date(savedAt);
  if (Number.isNaN(saved.getTime())) return true;
  if (now.getTime() - saved.getTime() > STALE_AFTER_HOURS * 3_600_000) return true;
  return dayIn(timeZone, saved) !== dayIn(timeZone, now);
}

/**
 * The body the phone sends for one change, or null when it is not a change the door takes. The
 * server builds it again from this shape (fieldSyncPayload) before the database sees it.
 */
export function syncBody(item: QueueItem): Record<string, unknown> | null {
  if (!(SYNC_KINDS as readonly string[]).includes(item.kind)) return null;
  const base = {
    client_change_id: item.id,
    owner_staff_id: item.ownerStaffId,
    kind: item.kind,
    job_id: item.jobId,
    changed_offline_at: item.at,
  };
  if (item.kind === "start" || item.kind === "complete")
    return {
      ...base,
      base_stage_changed_at: item.baseStageChangedAt ?? null,
      proof_note: item.kind === "complete" ? (item.proofNote ?? null) : null,
    };
  if (item.kind === "note")
    return { ...base, note: item.note ?? "", base_note: item.baseNote ?? null };
  if (!item.payment) return null;
  return {
    ...base,
    payment_kind: item.payment.kind,
    amount: item.payment.amount,
    payment_mode_id: item.payment.modeId,
    reference: item.payment.reference,
  };
}

const text = (v: unknown, max: number): string | null | undefined =>
  v === undefined || v === null
    ? null
    : typeof v === "string" && v.length <= max
      ? v.trim() || null
      : undefined;
const iso = (v: unknown) => typeof v === "string" && v.length <= 40 && !Number.isNaN(Date.parse(v));

/** Server side: the payload for the database door, or null when the shape is wrong. */
export function syncPayload(b: Record<string, unknown>): Record<string, unknown> | null {
  if (!isUuid(b.client_change_id) || !isUuid(b.owner_staff_id) || !isUuid(b.job_id)) return null;
  if (typeof b.kind !== "string" || !(SYNC_KINDS as readonly string[]).includes(b.kind))
    return null;
  if (!iso(b.changed_offline_at)) return null;
  const out: Record<string, unknown> = {
    client_change_id: b.client_change_id,
    owner_staff_id: b.owner_staff_id,
    kind: b.kind,
    job_id: b.job_id,
    changed_offline_at: b.changed_offline_at,
  };
  if (b.kind === "start" || b.kind === "complete") {
    if (b.base_stage_changed_at != null && !iso(b.base_stage_changed_at)) return null;
    const note = text(b.proof_note, 1000);
    if (note === undefined) return null;
    out.base_stage_changed_at = b.base_stage_changed_at ?? null;
    out.proof_note = b.kind === "complete" ? note : null;
  } else if (b.kind === "note") {
    const note = text(b.note, 1000);
    const baseNote = text(b.base_note, 1000);
    if (!note || baseNote === undefined) return null;
    out.note = note;
    out.base_note = baseNote;
  } else {
    if (b.payment_kind !== "advance" && b.payment_kind !== "final") return null;
    if (typeof b.amount !== "string" || cleanAmount(b.amount) !== b.amount) return null;
    if (!isUuid(b.payment_mode_id)) return null;
    const ref = text(b.reference, 80);
    if (ref === undefined) return null;
    out.payment_kind = b.payment_kind;
    out.amount = b.amount;
    out.payment_mode_id = b.payment_mode_id;
    out.reference = ref;
  }
  return out;
}

/**
 * Answers that stop the queue without losing anything: the change stays on the phone and is sent
 * again later (the company switched offline mode off or is read-only, or the person must sign in
 * again).
 */
export const KEEP_AND_STOP = [
  "offline_off",
  "not_signed_in",
  "signed_out",
  "forbidden",
  "not_yours",
  "company_read_only",
  "company_suspended",
  "module_off",
] as const;

/**
 * Is this answer about the moment, not about the change? Then the change stays on the phone. The
 * door says 401 and 403 only for the person's sign-in and the company's state, so every such
 * answer keeps it, also one with a reason this phone has never heard of (DL-5264).
 */
export function keepsChange(status: number, key: string): boolean {
  return (
    status >= 500 ||
    status === 401 ||
    status === 403 ||
    status === 429 ||
    key === "failed" ||
    (KEEP_AND_STOP as readonly string[]).includes(key)
  );
}

/**
 * A payment the server refused without keeping any record of it (no receipt, no review row): the
 * phone is the only place it is seen, so it survives sign-out until its owner clears it (DL-1585).
 */
export function keepThroughSignOut(r: SyncResult): boolean {
  return r.kind === "payment" && r.outcome === "refused" && !r.conflict;
}

/** Refusal keys with their own words; anything else shows the general line. */
export const OFFLINE_ERROR_KEYS = [
  "already_done",
  "not_found",
  "not_on_job",
  "not_allowed",
  "job_ended",
  "nothing_due",
  "more_than_due",
  "assigned_only",
  "pending_lead",
  "online_only_mode",
  "mode_invalid",
  "value_invalid",
  "note_too_long",
  "offline_off",
  "not_signed_in",
  "not_yours",
  "signed_out",
  "forbidden",
  "company_read_only",
  "company_suspended",
  "module_off",
  "photo_failed",
  "proof_needed",
  "amount_invalid",
  "request_key_used",
  "no_start_stage",
  "blocked",
] as const;

/** The language key for a refusal or note. */
export function reasonKey(key: string | null | undefined): string {
  return key && (OFFLINE_ERROR_KEYS as readonly string[]).includes(key)
    ? `offline.reasons.${key}`
    : "offline.reasons.other";
}

/** Pending changes for one job, newest last (the offline screen shows them on the job). */
export function pendingFor(queue: QueueItem[], jobId: string): QueueItem[] {
  return queue.filter((q) => q.jobId === jobId);
}

/** Stage the phone shows for a job: the last queued start or complete wins over the saved one. */
export function shownStage(job: OfflineJob, queue: QueueItem[]): "saved" | "started" | "completed" {
  const mine = pendingFor(queue, job.job.id).filter(
    (q) => q.kind === "start" || q.kind === "complete",
  );
  const last = mine[mine.length - 1];
  return last ? (last.kind === "start" ? "started" : "completed") : "saved";
}

/** What may be done offline on a job, from what the phone saved and what is already queued. */
export function offlineCan(job: OfflineJob, queue: QueueItem[]) {
  const stage = shownStage(job, queue);
  const open = job.job.is_open && stage !== "completed";
  const money = job.money;
  return {
    start: open && stage === "saved" && job.job.can.start,
    complete: open && (job.job.can.complete || stage === "started"),
    note: open,
    photo: open && job.job.can.add_proof && job.job.workspace.proof_of_delivery !== "none",
    payment: Boolean(
      open &&
      money &&
      money.can_record &&
      !money.external_driver &&
      (money.can_final || money.can_advance),
    ),
  };
}

/**
 * What still has to be taken at the door before Completed: the office accepts no finish without it
 * (DL-6217), so the phone says so while the person is still there. Null when nothing is missing.
 */
export function proofMissing(
  job: OfflineJob,
  queue: QueueItem[],
  typedNote: string,
): "photo" | "photo_or_note" | null {
  if (!job.job.completion_blockers.includes("proof_needed")) return null;
  const mine = pendingFor(queue, job.job.id);
  if (mine.some((q) => q.kind === "photo")) return null;
  if (job.job.workspace.proof_of_delivery !== "photo_or_note") return "photo";
  return typedNote.trim() || mine.some((q) => q.kind === "note" && q.note?.trim())
    ? null
    : "photo_or_note";
}

/** Kind of payment the phone records: the final one when the bill has an invoice, else an advance. */
export function paymentKind(job: OfflineJob): "final" | "advance" | null {
  const m = job.money;
  if (!m) return null;
  if (m.has_invoice) return m.can_final && Number(m.balance_due) > 0 ? "final" : null;
  return m.can_advance ? "advance" : null;
}

/** Money already queued on the phone for a job (in paise, so adding never drifts). */
export function queuedPaise(queue: QueueItem[], jobId: string): number {
  return pendingFor(queue, jobId)
    .filter((q) => q.kind === "payment" && q.payment)
    .reduce((s, q) => s + Math.round(Number(q.payment!.amount) * 100), 0);
}

/** A final payment may not pass what is still due after what is already queued. */
export function paymentCheck(job: OfflineJob, queue: QueueItem[], amount: string): string | null {
  const a = cleanAmount(amount);
  if (!a) return "amount_invalid";
  const kind = paymentKind(job);
  if (!kind) return "nothing_due";
  if (kind === "final") {
    const left = Math.round(Number(job.money!.balance_due) * 100) - queuedPaise(queue, job.job.id);
    if (Math.round(Number(a) * 100) > left) return "more_than_due";
  }
  return null;
}
