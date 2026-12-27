import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { answered } from "@/core/idempotency/keyed";
import { safeNext } from "@/modules/access/ui/next-path";
import { wentToSignIn } from "./ended-sign-in";

const place = { pathname: "/jobs/1", search: "?tab=bill", replace: vi.fn() };
const answer = (status: number, body: unknown = {}) =>
  vi.fn(() => Promise.resolve(new Response(JSON.stringify(body), { status })));

describe("a save without an answer, because the sign-in ended (DL-6225)", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    place.replace.mockClear();
    vi.stubGlobal("location", place);
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it("leads to sign-in and from there back to the page", async () => {
    vi.stubGlobal("fetch", answer(401, { error: "signed_out" }));
    const left = wentToSignIn();
    await vi.advanceTimersByTimeAsync(10_000);
    expect(await left).toBe(true);
    expect(place.replace).toHaveBeenCalledWith("/sign-in?next=%2Fjobs%2F1");
    // The sign-in page leads only to a plain page of this site, so the filters stay behind.
    expect(safeNext("/today", "/jobs/1")).toBe("/jobs/1");
  });

  it("leads the people of a suspended company to the page that says why", async () => {
    vi.stubGlobal("fetch", answer(401, { error: "company_suspended" }));
    const left = wentToSignIn();
    await vi.advanceTimersByTimeAsync(10_000);
    await left;
    expect(place.replace).toHaveBeenCalledWith("/suspended");
  });

  it("stays on the page while the sign-in is good, or when nothing answers at all", async () => {
    const lost = () => Promise.reject(new TypeError("Failed to fetch"));
    const unsure = answer(401, { status: "unknown" });
    for (const fetch of [answer(200), answer(500), unsure, vi.fn(lost)]) {
      vi.stubGlobal("fetch", fetch);
      expect((await answered(lost as () => Promise<{ ok: boolean }>)).ok).toBe(false);
      expect(fetch).toHaveBeenCalledTimes(1);
    }
    expect(place.replace).not.toHaveBeenCalled();
  });
});
