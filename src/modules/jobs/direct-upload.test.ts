import { beforeEach, describe, expect, it, vi } from "vitest";
import { metaOf, uploadDirect } from "./direct-upload";

const send = vi.fn();
vi.mock("@/core/files/send-to-ticket", () => ({ sendFile: (...a: unknown[]) => send(...a) }));

const file = new File(["x"], "p.jpg", { type: "image/jpeg" });
const meta = metaOf("j1", file, "proof_of_delivery");
const KEY = "11111111-1111-4111-8111-111111111111";
const prepare = vi.fn();
const abandon = vi.fn();

beforeEach(() => {
  prepare
    .mockReset()
    .mockResolvedValue({ ok: true, data: { attachmentId: "a1", path: "p", token: "t" } });
  abandon.mockReset().mockResolvedValue({ ok: true });
  send.mockReset().mockResolvedValue("arrived");
});

describe("a file sent straight to storage", () => {
  it("is taken off again when the picture did not get through", async () => {
    send.mockResolvedValue("no_answer");
    expect((await uploadDirect(prepare, abandon, meta, file)).ok).toBe(false);
    expect(abandon).toHaveBeenCalledWith("a1", expect.any(String));
  });

  it("keeps its record when a sender will try the same file again (DL-6217)", async () => {
    send.mockResolvedValueOnce("no_answer");
    expect(await uploadDirect(prepare, abandon, meta, file, { key: KEY })).toMatchObject({
      ok: false,
      isLost: true,
    });
    expect(abandon).not.toHaveBeenCalled();
    expect((await uploadDirect(prepare, abandon, meta, file, { key: KEY })).ok).toBe(true);
    expect(prepare.mock.calls.map((c) => c[1])).toEqual([KEY, KEY]);
  });

  it("is taken off when storage answered no, also for a sender that tries again", async () => {
    send.mockResolvedValue("refused");
    const r = await uploadDirect(prepare, abandon, meta, file, { key: KEY });
    expect(r).toEqual({ ok: false, errors: ["failed"] });
    expect(abandon).toHaveBeenCalledTimes(1);
  });

  it("counts as sent when the picture is there from an earlier try", async () => {
    send.mockResolvedValue("already");
    expect((await uploadDirect(prepare, abandon, meta, file, { key: KEY })).ok).toBe(true);
    prepare.mockResolvedValue({
      ok: true,
      data: { attachmentId: "a1", path: "p", token: "", isStored: true },
    });
    send.mockClear();
    expect((await uploadDirect(prepare, abandon, meta, file, { key: KEY })).ok).toBe(true);
    expect(send).not.toHaveBeenCalled();
    expect(abandon).not.toHaveBeenCalled();
  });
});
