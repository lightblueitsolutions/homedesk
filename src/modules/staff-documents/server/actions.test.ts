import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// The read link of a staff document lives 60 seconds and is made only after the door has logged
// the view (review S3). A later edit cannot quietly lengthen it or skip the door.

const createSignedUrl = vi.fn(async () => ({
  data: { signedUrl: "https://x.test/sign?token=t" },
  error: null,
}));
const door = vi.fn();
vi.mock("./door", () => ({ door: (...a: unknown[]) => door(...a) }));
vi.mock("@/core/auth/access", () => ({ getAccess: vi.fn(async () => null) }));
vi.mock("@/core/auth/supabase", () => ({
  userClient: vi.fn(),
  serverKeyClient: () => ({ storage: { from: (bucket: string) => ({ createSignedUrl, bucket }) } }),
}));

const { openStaffDocument } = await import("./actions");
const ID = "00000000-0000-4000-8000-000000000101";

describe("opening a staff document", () => {
  beforeEach(() => {
    createSignedUrl.mockClear();
    door.mockReset();
  });

  it("asks the door first, then makes a 60-second link for the path it returned", async () => {
    door.mockResolvedValue({ ok: true, data: { storage_path: "t/staff/s/f.jpg" } });
    const r = await keyed(openStaffDocument, "test")(ID);
    expect(door).toHaveBeenCalledWith("open", { document_id: ID }, expect.any(String));
    expect(createSignedUrl).toHaveBeenCalledWith("t/staff/s/f.jpg", 60);
    expect(r).toEqual({ ok: true, data: { url: "https://x.test/sign?token=t" } });
  });

  it("makes no link when the door refuses", async () => {
    door.mockResolvedValue({ ok: false, errors: ["not_found"] });
    const r = await keyed(openStaffDocument, "test")(ID);
    expect(createSignedUrl).not.toHaveBeenCalled();
    expect(r).toEqual({ ok: false, errors: ["not_found"] });
  });

  it("refuses a malformed id without calling anything", async () => {
    const r = await keyed(openStaffDocument, "test")("x");
    expect(door).not.toHaveBeenCalled();
    expect(r.ok).toBe(false);
  });
});
