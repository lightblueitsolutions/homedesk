import { describe, expect, it } from "vitest";
import { AttemptWindow, Gate } from "@/core/auth/throttle";

describe("per-address sign-in limit (re-review R1)", () => {
  it("allows 30 requests a minute from one address, then refuses until the minute passes", () => {
    let now = 0;
    const w = new AttemptWindow(30, 60_000, () => now);
    for (let i = 0; i < 30; i++) expect(w.allow("1.2.3.4")).toBe(true);
    expect(w.allow("1.2.3.4")).toBe(false);
    expect(w.allow("5.6.7.8")).toBe(true);
    now = 60_001;
    expect(w.allow("1.2.3.4")).toBe(true);
  });
  it("puts visitors whose address cannot be read in one shared bucket", () => {
    const w = new AttemptWindow(2, 60_000, () => 0);
    expect(w.allow(null)).toBe(true);
    expect(w.allow(null)).toBe(true);
    expect(w.allow(null)).toBe(false);
  });
});

describe("password checks at the same moment (re-review R1)", () => {
  it("runs at most 4 at once; the rest wait their turn and all finish", async () => {
    const gate = new Gate(4, 100);
    let running = 0;
    let peak = 0;
    const work = async () => {
      running++;
      peak = Math.max(peak, running);
      await new Promise((r) => setTimeout(r, 5));
      running--;
      return "done";
    };
    const results = await Promise.all(Array.from({ length: 20 }, () => gate.run(work)));
    expect(peak).toBe(4);
    expect(results.every((r) => r === "done")).toBe(true);
  });
  it("refuses at once when too many are already waiting", async () => {
    const gate = new Gate(1, 2);
    let release!: () => void;
    const blocker = new Promise<void>((r) => (release = r));
    const first = gate.run(() => blocker.then(() => "first"));
    const waiting = [gate.run(async () => "a"), gate.run(async () => "b")];
    expect(await gate.run(async () => "too many")).toBeNull();
    release();
    expect(await first).toBe("first");
    expect(await Promise.all(waiting)).toEqual(["a", "b"]);
  });
  it("frees the slot when the work fails", async () => {
    const gate = new Gate(1, 0);
    await expect(gate.run(async () => Promise.reject(new Error("db down")))).rejects.toThrow();
    expect(await gate.run(async () => "next")).toBe("next");
  });
});

describe("sign-in standard limits (DL-2866)", () => {
  it("allows 10 email codes per address in 5 minutes and 60 username checks a minute", async () => {
    const { CODES_PER_ADDRESS, USERNAME_CHECKS_PER_MINUTE } = await import("@/core/auth/throttle");
    expect(CODES_PER_ADDRESS).toBe(10);
    expect(USERNAME_CHECKS_PER_MINUTE).toBe(60);
  });
});
