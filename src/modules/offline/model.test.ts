import { describe, expect, it } from "vitest";
import {
  cleanAmount,
  isStale,
  keepThroughSignOut,
  offlineCan,
  packFormats,
  paymentCheck,
  paymentKind,
  proofMissing,
  reasonKey,
  shownStage,
  syncBody,
  syncPayload,
  type OfflineJob,
  type QueueItem,
} from "./model";

const STAFF = "11111111-1111-4111-8111-111111111111";
const TENANT = "22222222-2222-4222-8222-222222222222";
const JOB = "33333333-3333-4333-8333-333333333333";
const MODE = "44444444-4444-4444-8444-444444444444";

function job(
  over: Partial<OfflineJob["job"]> = {},
  money: Partial<NonNullable<OfflineJob["money"]>> | null = {},
): OfflineJob {
  return {
    job: {
      id: JOB,
      job_number: "1001",
      workspace: { name: "Home care", type: "service", proof_of_delivery: "photo_or_note" },
      branch: null,
      stage: { name: "Dispatched", tag: "dispatched", colour: "purple" },
      is_open: true,
      requested_on: "2026-11-24",
      requested_window: null,
      needs_text: "Dressing",
      proof_note: null,
      entered_at: "2026-11-24T03:00:00Z",
      stage_changed_at: "2026-11-24T04:00:00Z",
      customer: { name: "A", mobile: null },
      address: null,
      location_link: null,
      can: { start: true, complete: false, add_proof: true },
      completion_blockers: [],
      ...over,
    },
    money:
      money === null
        ? null
        : {
            balance_due: 500,
            has_invoice: true,
            can_record: true,
            can_final: true,
            can_advance: true,
            external_driver: false,
            ...money,
          },
  };
}

const item = (over: Partial<QueueItem>): QueueItem => ({
  id: "55555555-5555-4555-8555-555555555555",
  ownerStaffId: STAFF,
  tenantId: TENANT,
  kind: "start",
  jobId: JOB,
  jobNumber: "1001",
  at: "2026-11-24T05:00:00.000Z",
  ...over,
});

describe("offline change shape", () => {
  it("sends a start with what the phone last saw", () => {
    const b = syncBody(item({ kind: "start", baseStageChangedAt: "2026-11-24T04:00:00Z" }));
    expect(b).toMatchObject({
      kind: "start",
      base_stage_changed_at: "2026-11-24T04:00:00Z",
      proof_note: null,
    });
    expect(syncPayload(b!)).toMatchObject({ kind: "start", owner_staff_id: STAFF });
  });

  it("sends a payment with its own id as the one-time key and checks the amount", () => {
    const b = syncBody(
      item({
        kind: "payment",
        payment: {
          kind: "final",
          amount: "250.50",
          modeId: MODE,
          modeName: "Cash",
          reference: null,
        },
      }),
    )!;
    expect(b.client_change_id).toBe("55555555-5555-4555-8555-555555555555");
    expect(syncPayload(b)).toMatchObject({ amount: "250.50", payment_kind: "final" });
    expect(syncPayload({ ...b, amount: "-5" })).toBeNull();
    expect(syncPayload({ ...b, amount: "1.234" })).toBeNull();
    expect(syncPayload({ ...b, payment_kind: "refund" })).toBeNull();
  });

  it("never sends a photo, cash handover or any other kind through the door", () => {
    expect(syncBody(item({ kind: "photo" }))).toBeNull();
    expect(syncPayload({ ...syncBody(item({}))!, kind: "cash_handover" })).toBeNull();
    expect(syncPayload({ ...syncBody(item({}))!, kind: "new_customer" })).toBeNull();
  });

  it("refuses a change without ids or time", () => {
    const b = syncBody(item({}))!;
    expect(syncPayload({ ...b, job_id: "x" })).toBeNull();
    expect(syncPayload({ ...b, owner_staff_id: undefined })).toBeNull();
    expect(syncPayload({ ...b, changed_offline_at: "yesterday-ish" })).toBeNull();
  });

  it("needs a note for a note change", () => {
    expect(
      syncPayload({ ...syncBody(item({ kind: "note", note: "Left at door" }))! }),
    ).toMatchObject({
      note: "Left at door",
    });
    expect(syncPayload({ ...syncBody(item({ kind: "note", note: "" }))! })).toBeNull();
  });
});

describe("what the offline screen allows", () => {
  it("starts once, then completes; nothing after completing", () => {
    const j = job();
    expect(offlineCan(j, []).start).toBe(true);
    const started = [item({ kind: "start" })];
    expect(shownStage(j, started)).toBe("started");
    expect(offlineCan(j, started)).toMatchObject({ start: false, complete: true });
    const done = [
      ...started,
      item({ id: "66666666-6666-4666-8666-666666666666", kind: "complete" }),
    ];
    expect(offlineCan(j, done)).toMatchObject({
      start: false,
      complete: false,
      payment: false,
      note: false,
    });
  });

  it("no payment with an external driver or without the right", () => {
    expect(offlineCan(job({}, { external_driver: true }), []).payment).toBe(false);
    expect(offlineCan(job({}, { can_record: false }), []).payment).toBe(false);
    expect(offlineCan(job({}, null), []).payment).toBe(false);
  });

  it("final payment when invoiced, advance otherwise; never more than due", () => {
    expect(paymentKind(job())).toBe("final");
    expect(paymentKind(job({}, { has_invoice: false }))).toBe("advance");
    expect(paymentKind(job({}, { balance_due: 0 }))).toBeNull();
    const queued = [
      item({
        kind: "payment",
        payment: { kind: "final", amount: "300", modeId: MODE, modeName: "Cash", reference: null },
      }),
    ];
    expect(paymentCheck(job(), queued, "200")).toBeNull();
    expect(paymentCheck(job(), queued, "200.01")).toBe("more_than_due");
    expect(paymentCheck(job(), [], "abc")).toBe("amount_invalid");
  });
});

describe("stale saved jobs", () => {
  const now = new Date("2026-11-24T10:00:00Z");
  it("fresh the same day, stale after 12 hours or on another day", () => {
    expect(isStale("2026-11-24T08:00:00Z", now, "Asia/Kolkata")).toBe(false);
    expect(isStale("2026-11-23T21:00:00Z", now, "Asia/Kolkata")).toBe(true);
    expect(isStale("2026-11-23T17:00:00Z", now, "Asia/Kolkata")).toBe(true);
    expect(isStale(undefined, now, "Asia/Kolkata")).toBe(true);
  });
});

describe("what survives sign-out", () => {
  const r = (over: Record<string, unknown>) => ({
    id: "x",
    ownerStaffId: STAFF,
    jobNumber: "1001",
    kind: "payment" as const,
    outcome: "refused" as const,
    key: "not_found",
    conflict: false,
    at: "2026-11-24T05:00:00Z",
    sentAt: "2026-11-24T06:00:00Z",
    ...over,
  });
  it("keeps only a refused payment the server holds no record of", () => {
    expect(keepThroughSignOut(r({}))).toBe(true);
    expect(keepThroughSignOut(r({ conflict: true }))).toBe(false);
    expect(keepThroughSignOut(r({ outcome: "applied", key: null }))).toBe(false);
    expect(keepThroughSignOut(r({ kind: "start" }))).toBe(false);
  });
});

describe("wording", () => {
  it("known refusals have their own words, others a general line", () => {
    expect(reasonKey("job_ended")).toBe("offline.reasons.job_ended");
    expect(reasonKey("refused_23514")).toBe("offline.reasons.other");
    expect(cleanAmount("1,250.5")).toBe("1250.5");
  });
});

describe("formats saved with the jobs", () => {
  it("uses the company's own, or only the time zone and currency of an older pack", () => {
    const own = { ...packFormats(null), dateFormat: "MM/DD/YYYY" as const };
    const pack = {
      enabled: true,
      staff_id: "s",
      tenant_id: "t",
      time_zone: "Asia/Dubai",
      currency: "AED",
    };
    expect(packFormats({ ...pack, formats: own })).toEqual(own);
    expect(packFormats(pack)).toMatchObject({ timeZone: "Asia/Dubai", currencyCode: "AED" });
  });
});

describe("what is missing at the door before Completed (DL-6217)", () => {
  const waiting = (kind: QueueItem["kind"], over: Partial<QueueItem> = {}) =>
    ({ kind, jobId: JOB, ...over }) as QueueItem;
  const need = (rule: string) =>
    job({
      completion_blockers: ["proof_needed"],
      workspace: { name: "D", type: "product_delivery", proof_of_delivery: rule },
    });
  it("asks for the photo where only a photo is a proof", () => {
    expect(proofMissing(job(), [], "")).toBeNull();
    expect(proofMissing(need("photo"), [], "left at the door")).toBe("photo");
    expect(proofMissing(need("photo"), [waiting("photo")], "")).toBeNull();
    expect(proofMissing(need("photo"), [waiting("photo", { jobId: "other" })], "")).toBe("photo");
  });
  it("takes a note where a note is enough", () => {
    expect(proofMissing(need("photo_or_note"), [], " ")).toBe("photo_or_note");
    expect(proofMissing(need("photo_or_note"), [], "left at the door")).toBeNull();
    expect(proofMissing(need("photo_or_note"), [waiting("note", { note: "x" })], "")).toBeNull();
  });
  it("says in words why a finish without its photo was refused", () => {
    expect(reasonKey("proof_needed")).toBe("offline.reasons.proof_needed");
  });
});
