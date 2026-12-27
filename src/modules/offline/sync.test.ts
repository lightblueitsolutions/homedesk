import { beforeEach, describe, expect, it, vi } from "vitest";
import type { QueueItem, SyncResult } from "./model";

// The phone's store, in memory.
let queue: QueueItem[] = [];
let results: SyncResult[] = [];
let isFull = false;
const markStopped = vi.fn();
const markWaiting = vi.fn();
let pack: { enabled: boolean; staff_id: string; tenant_id: string } | null = null;
vi.mock("./store", () => ({
  listQueue: async () => [...queue],
  settle: async (seq: number, r: SyncResult) => {
    queue = queue.filter((q) => q.seq !== seq);
    results.push(r);
  },
  countTry: async (item: QueueItem) => {
    if (isFull) throw new DOMException("full", "QuotaExceededError");
    queue = queue.map((q) =>
      q.seq === item.seq
        ? { ...q, tries: (q.tries ?? 0) + 1, firstTryAt: q.firstTryAt ?? new Date().toISOString() }
        : q,
    );
  },
  markStopped: (...a: unknown[]) => markStopped(...a),
  markWaiting: (...a: unknown[]) => markWaiting(...a),
  loadPack: async () => pack,
  savePack: vi.fn(),
  wipe: vi.fn(),
}));
const upload = vi.fn();
vi.mock("@/modules/jobs/direct-upload", async (real) => ({
  ...(await real<typeof import("@/modules/jobs/direct-upload")>()),
  uploadDirect: (...a: unknown[]) => upload(...a),
}));

import { fieldExtrasErrorKeys } from "@/modules/field-extras/model";
import { fieldErrorKey } from "@/modules/field/model";
import { errorKeysFrom as jobsKeys } from "@/modules/jobs/model";
import { locateErrorKey } from "@/modules/locate/model";
import { errorKeysFrom as moneyKeys } from "@/modules/money/model";
import { flush, photoWaits } from "./sync";

const owner = { staffId: "s1", tenantId: "t1" };
const photos = { prepare: vi.fn(), abandon: vi.fn() };
let seq = 0;
const item = (kind: QueueItem["kind"], jobId: string, over: Partial<QueueItem> = {}): QueueItem => {
  seq += 1;
  return {
    seq,
    id: `00000000-0000-4000-8000-${String(seq).padStart(12, "0")}`,
    ownerStaffId: owner.staffId,
    tenantId: owner.tenantId,
    kind,
    jobId,
    jobNumber: jobId,
    at: "2026-12-26T10:00:00Z",
    baseStageChangedAt: null,
    ...(kind === "photo"
      ? { photo: { blob: new Blob(["x"]), name: "p.jpg", type: "image/jpeg" } }
      : {}),
    ...(kind === "payment"
      ? { payment: { kind: "final", amount: "10", modeId: "m", modeName: "Cash", reference: null } }
      : {}),
    ...over,
  } as QueueItem;
};
const door = vi.fn();
const sent = () => door.mock.calls.map((c) => JSON.parse((c[1] as RequestInit).body as string));

beforeEach(() => {
  queue = [];
  results = [];
  isFull = false;
  pack = { enabled: true, staff_id: owner.staffId, tenant_id: owner.tenantId };
  markStopped.mockReset();
  markWaiting.mockReset();
  upload.mockReset().mockResolvedValue({ ok: true });
  door
    .mockReset()
    .mockImplementation(async () => new Response(JSON.stringify({ outcome: "applied" })));
  vi.stubGlobal("fetch", door);
});

describe("a proof photo taken without a connection (DL-6217)", () => {
  it("is sent before the finish step", async () => {
    queue = [item("photo", "j1"), item("complete", "j1")];
    upload.mockImplementation(async () => {
      expect(door).not.toHaveBeenCalled();
      return { ok: true };
    });
    expect(await flush(owner, photos)).toMatchObject({ sent: 2, left: 0 });
    expect(queue).toEqual([]);
  });

  it("stays on the phone when the line drops, and its order waits for it; the rest goes on", async () => {
    queue = [
      item("photo", "j1"),
      item("complete", "j1"),
      item("complete", "j2"),
      item("payment", "j1"),
    ];
    upload.mockResolvedValueOnce({ ok: false, errors: ["failed"], isLost: true });
    expect(await flush(owner, photos)).toMatchObject({ sent: 2, left: 2, stoppedBy: "photo" });
    expect(sent().map((b) => `${b.kind} ${b.job_id}`)).toEqual(["complete j2", "payment j1"]);
    expect(queue.map((q) => q.kind)).toEqual(["photo", "complete"]);
    expect(await photoWaits("j1")).toBe(true);

    expect(await flush(owner, photos)).toMatchObject({ sent: 2, left: 0 });
    expect(upload.mock.calls[0]![4]).toEqual(upload.mock.calls[1]![4]);
    expect(await photoWaits("j1")).toBe(false);
  });

  it("is tried again as a new record when the server could not take it, and given up after five tries over a quarter of an hour", async () => {
    queue = [item("photo", "j1"), item("complete", "j1")];
    upload.mockResolvedValue({ ok: false, errors: ["failed"] });
    door.mockImplementation(
      async () => new Response(JSON.stringify({ outcome: "refused", key: "proof_needed" })),
    );
    // Many tries within a few minutes are one short fault, not a photo the server will never take.
    vi.useFakeTimers({ toFake: ["Date"], now: new Date("2026-12-26T10:00:00Z") });
    try {
      for (let i = 0; i < 6; i++) expect(await flush(owner, photos)).toMatchObject({ left: 2 });
      expect(door).not.toHaveBeenCalled();
      vi.setSystemTime(new Date("2026-12-26T10:16:00Z"));
      expect(await flush(owner, photos)).toMatchObject({ refused: 2, left: 0 });
    } finally {
      vi.useRealTimers();
    }
    expect(new Set(upload.mock.calls.map((c) => (c[4] as { key: string }).key)).size).toBe(7);
    expect(results.map((r) => r.key)).toEqual(["photo_failed", "proof_needed"]);
  });

  it.each(["not_signed_in", "forbidden"])(
    "is never thrown away because the sign-in ended (%s)",
    async (key) => {
      queue = [item("photo", "j1"), item("complete", "j1")];
      upload.mockResolvedValue({ ok: false, errors: [key] });
      expect(await flush(owner, photos)).toMatchObject({ refused: 0, left: 2, stoppedBy: key });
      expect(queue.map((q) => q.kind)).toEqual(["photo", "complete"]);
    },
  );

  it("never holds back a payment: not at sign-out, not when sending it breaks, not on a full phone", async () => {
    const start = () => [item("photo", "j1"), item("payment", "j1")];
    queue = start();
    expect(await flush(owner)).toMatchObject({ sent: 1, left: 1 });
    queue = start();
    upload.mockRejectedValueOnce(new Error("Server Action not found"));
    expect(await flush(owner, photos)).toMatchObject({ sent: 1, left: 1 });
    queue = start();
    isFull = true;
    upload.mockResolvedValueOnce({ ok: false, errors: ["failed"] });
    expect(await flush(owner, photos)).toMatchObject({ sent: 1, left: 1 });
    expect(queue.map((q) => q.kind)).toEqual(["photo"]);
  });

  it("frees its order when the phone can no longer read it, or when another photo arrived", async () => {
    const gone = new Blob(["x"]);
    gone.slice = () =>
      ({ arrayBuffer: () => Promise.reject(new Error("NotReadableError")) }) as never;
    queue = [item("photo", "j1", { photo: { blob: gone, name: "p.jpg", type: "image/jpeg" } })];
    expect(await flush(owner, photos)).toMatchObject({ refused: 1, left: 0 });
    expect(upload).not.toHaveBeenCalled();

    queue = [item("photo", "j1"), item("photo", "j1"), item("complete", "j1")];
    upload.mockResolvedValueOnce({ ok: false, errors: ["failed"], isLost: true });
    expect(await flush(owner, photos)).toMatchObject({ sent: 2, left: 1 });
    expect(queue.map((q) => q.kind)).toEqual(["photo"]);
  });

  it("is asked about only for the person who is signed in, while offline mode is on", async () => {
    queue = [item("photo", "j1")];
    expect(await photoWaits("j1")).toBe(true);
    pack = { ...pack!, staff_id: "s2" };
    expect(await photoWaits("j1")).toBe(false);
    pack = null;
    expect(await photoWaits("j1")).toBe(false);
  });

  it("is given up at once when the rules refuse it", async () => {
    queue = [item("photo", "j1")];
    upload.mockResolvedValue({ ok: false, errors: ["photo_limit"] });
    expect(await flush(owner, photos)).toMatchObject({ refused: 1, left: 0 });
  });
});

describe("an answer that is not about the change itself (DL-5264)", () => {
  const answer = (status: number, error?: string) =>
    door.mockImplementation(
      async () => new Response(JSON.stringify(error ? { error } : {}), { status }),
    );

  it.each([
    [403, "company_read_only"],
    [401, "company_suspended"],
    [401, "signed_out"],
    [403, "module_off"],
    [403, "a_reason_added_later"],
  ])("keeps everything on the phone, in order (%i %s)", async (status, key) => {
    queue = [item("start", "j1"), item("payment", "j1"), item("complete", "j1")];
    answer(status, key);
    expect(await flush(owner, photos)).toMatchObject({
      sent: 0,
      refused: 0,
      left: 3,
      stoppedBy: key,
    });
    expect(queue.map((q) => q.kind)).toEqual(["start", "payment", "complete"]);
    expect(results).toEqual([]);
    // The list says why; a reason this phone does not know reads "Open HomeDesk again".
    expect(markStopped).toHaveBeenCalledWith(
      queue[0],
      key === "a_reason_added_later" ? "forbidden" : key,
    );
    expect(door).toHaveBeenCalledTimes(1);

    // The company can save again: the same changes go out, each once, as they were made.
    door
      .mockReset()
      .mockImplementation(async () => new Response(JSON.stringify({ outcome: "applied" })));
    expect(await flush(owner, photos)).toMatchObject({ sent: 3, left: 0 });
    expect(sent().map((b) => b.kind)).toEqual(["start", "payment", "complete"]);
  });

  it("keeps a photo of an overdue company, however often it is tried", async () => {
    queue = [item("photo", "j1"), item("payment", "j1")];
    upload.mockResolvedValue({ ok: false, errors: ["company_read_only"] });
    for (let i = 0; i < 7; i++)
      expect(await flush(owner, photos)).toMatchObject({
        refused: 0,
        left: 2,
        stoppedBy: "company_read_only",
      });
    expect(queue.map((q) => q.kind)).toEqual(["photo", "payment"]);
  });

  it("does not delete a photo because the sign-in ended while it was sent", async () => {
    queue = [item("photo", "j1")];
    upload.mockResolvedValue({ ok: false, errors: ["not_allowed"] });
    expect(await flush(owner, photos)).toMatchObject({ refused: 0, left: 1 });
    expect(queue.map((q) => q.kind)).toEqual(["photo"]);
  });

  it("no longer names a reason that is over", async () => {
    queue = [item("photo", "j1", { status: "stopped", stopKey: "company_read_only" })];
    upload.mockResolvedValue({ ok: false, errors: ["failed"], isLost: true });
    await flush(owner, photos);
    expect(markWaiting).toHaveBeenCalledWith(queue[0]);
  });

  // The answers of the photo's own path come from the order rules; a reason these lists do not
  // know turns into "not allowed", and the field screens would blame the person or the connection.
  it("is a reason of its own in every list the field screens use", () => {
    const e = { code: "42501", hint: "company_read_only" };
    expect([
      ...jobsKeys(e),
      ...moneyKeys(e),
      ...fieldExtrasErrorKeys(e),
      fieldErrorKey(e.hint),
      locateErrorKey(e.hint),
    ]).toEqual(Array(5).fill("company_read_only"));
  });

  it("still takes a change off the phone when the change itself is refused", async () => {
    queue = [item("start", "j1")];
    answer(404, "not_found");
    expect(await flush(owner, photos)).toMatchObject({ refused: 1, left: 0 });
    expect(results.map((r) => r.key)).toEqual(["not_found"]);
  });
});
