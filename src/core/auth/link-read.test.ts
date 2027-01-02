import { beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.fn();
vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));
vi.mock("@/modules/sms/server/deliver", () => ({ deliverAndStrip: vi.fn() }));

const code = "a".repeat(43);
const { loadTracking } = await import("@/modules/field/server/tracking");
const { loadBookingPage, sessionInfo, freeSlots } = await import("@/modules/booking/server/public");
const { loadLocatePage } = await import("@/modules/locate/server/public");
const { loadWalletPage } = await import("@/modules/memberships/server/data");
const { GET } = await import("@/app/api/track/[code]/route");

const uuid = "00000000-0000-4000-8000-000000000001";
const pages: [string, () => Promise<unknown>][] = [
  ["tracking", () => loadTracking(code, null, false)],
  ["booking", () => loadBookingPage(code, null)],
  ["location", () => loadLocatePage(code, null)],
  ["wallet", () => loadWalletPage(code)],
];

describe("a customer's link while the database does not answer (DL-6231)", () => {
  beforeEach(() => rpc.mockReset());

  it.each(pages)("the %s page stops instead of calling the link wrong", async (_name, load) => {
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    await expect(load()).rejects.toThrow("could not be read 57014");
    rpc.mockResolvedValue({ data: { state: "not_found" }, error: null });
    expect(await load()).toMatchObject({ state: "not_found" });
  });

  it("an open tracking page gets no answer, so it keeps what it shows", async () => {
    const ask = () => GET(new Request("https://x.test"), { params: Promise.resolve({ code }) });
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    expect((await ask()).status).toBe(503);
    rpc.mockResolvedValue({ data: { state: "completed" }, error: null });
    const good = await ask();
    expect(good.status).toBe(200);
    expect(await good.json()).toEqual({ state: "completed" });
  });

  it("a booking on the way is not told that its session ended", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    expect(await sessionInfo("b".repeat(43), null)).toEqual({ state: "failed" });
    expect(await freeSlots("b".repeat(43), uuid, "2026-12-28")).toEqual({ state: "failed" });
  });
});
