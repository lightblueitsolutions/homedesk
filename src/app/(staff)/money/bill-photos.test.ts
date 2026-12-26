import { beforeEach, describe, expect, it, vi } from "vitest";

// The server action with its outside world replaced: who is signed in, and their own database client.
let me: { kind: string; tenantId: string; isOwner: boolean } | null;
const update = vi.fn();
const answer = vi.fn();
vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => me }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => null }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => {
    throw new Error("the service key is not needed here");
  },
  userClient: async () => ({
    from: (table: string) => ({
      update: (row: unknown) => ({
        eq: (column: string, value: string) => ({
          select: async () => {
            update(table, row, column, value);
            return answer();
          },
        }),
      }),
    }),
  }),
}));

const { saveBillPhotoCheck } = await import("./bill-photos");

describe("saveBillPhotoCheck (server action, DL-5741)", () => {
  beforeEach(() => {
    me = { kind: "staff", tenantId: "t1", isOwner: true };
    update.mockReset();
    answer.mockReset().mockReturnValue({ data: [{ is_bill_photo_check_on: true }], error: null });
  });

  it("saves the switch of the Super Admin's own company, as that person", async () => {
    expect(await saveBillPhotoCheck(true)).toEqual({ ok: true, data: { isOn: true } });
    expect(update).toHaveBeenCalledExactlyOnceWith(
      "tenant_settings",
      { is_bill_photo_check_on: true },
      "tenant_id",
      "t1",
    );
  });
  it("refuses anyone else, and anything but on or off, before the database", async () => {
    expect((await saveBillPhotoCheck("true")).ok).toBe(false);
    me = { kind: "staff", tenantId: "t1", isOwner: false };
    expect(await saveBillPhotoCheck(true)).toEqual({ ok: false, errors: ["not_allowed"] });
    me = null;
    expect(await saveBillPhotoCheck(true)).toEqual({ ok: false, errors: ["not_signed_in"] });
    expect(update).not.toHaveBeenCalled();
  });
  it("never says saved when the database changed nothing", async () => {
    // Row rules hide a refused row instead of raising an error.
    answer.mockReturnValue({ data: [], error: null });
    expect(await saveBillPhotoCheck(true)).toEqual({ ok: false, errors: ["not_allowed"] });
    answer.mockReturnValue({ data: null, error: { message: "boom" } });
    expect((await saveBillPhotoCheck(true)).ok).toBe(false);
  });
});
