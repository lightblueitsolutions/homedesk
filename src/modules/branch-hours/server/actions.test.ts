import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({ data: { ok: true, data: { changed_days: 1 } }, error: null }));
let signedIn = true;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => (signedIn ? { kind: "staff" } : null),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const { addCompanyHolidays, addHoliday, removeCompanyHoliday, removeHoliday, saveWeek } =
  await import("./actions");

const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const days = ([1, 2, 3, 4, 5, 6, 7] as const).map((w) => ({
  weekday: w,
  isOpen: w < 7,
  opensAt: w < 7 ? "09:00" : "",
  closesAt: w < 7 ? "21:00" : "",
}));

beforeEach(() => {
  rpc.mockClear();
  signedIn = true;
});

describe("branch hours server actions", () => {
  it("sends one door call with the week, closed days without times", async () => {
    expect(await keyed(saveWeek, "test")({ branchId: BRANCH, days })).toEqual({
      ok: true,
      data: { changed_days: 1 },
    });
    expect(rpc).toHaveBeenCalledOnce();
    const [fn, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(fn).toBe("keyed_action");
    expect(args.p_door).toBe("branch_hours_action");
    expect(args.p_action).toBe("save_week");
    expect(args.p_ip).toBe("198.18.0.1");
    const sent = (args.p_args as { days: Array<Record<string, unknown>> }).days;
    expect(sent[6]).toEqual({ weekday: 7, is_open: false });
    expect(sent[0]).toEqual({ weekday: 1, is_open: true, opens_at: "09:00", closes_at: "21:00" });
  });

  it("refuses malformed input before calling the database", async () => {
    expect((await keyed(saveWeek, "test")({ branchId: "nope", days })).ok).toBe(false);
    expect((await keyed(saveWeek, "test")({ branchId: BRANCH, days: days.slice(0, 6) })).ok).toBe(
      false,
    );
    expect(
      await keyed(
        saveWeek,
        "test",
      )({ branchId: BRANCH, days: days.map((d) => ({ ...d, opensAt: "9" })) }),
    ).toEqual({ ok: false, errors: ["time_invalid"] });
    expect(
      await keyed(addHoliday, "test")({ branchId: BRANCH, on: "2031-02-30", name: "x" }),
    ).toEqual({
      ok: false,
      errors: ["date_invalid"],
    });
    expect(
      await keyed(addHoliday, "test")({ branchId: BRANCH, on: "2031-02-03", name: "  " }),
    ).toEqual({
      ok: false,
      errors: ["holiday_name_invalid"],
    });
    expect((await keyed(removeHoliday, "test")({ branchId: BRANCH, holidayId: "x" })).ok).toBe(
      false,
    );
    expect(rpc).not.toHaveBeenCalled();
  });

  it("sends the company's holidays in one call, and only whole rows", async () => {
    const row = { on: "2031-02-03", name: " Festival ", isYearly: true };
    expect((await keyed(addCompanyHolidays, "test")([row])).ok).toBe(true);
    const [, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(args.p_action).toBe("add_company_holidays");
    expect(args.p_args).toEqual({
      holidays: [{ holiday_on: "2031-02-03", name: "Festival", is_yearly: true }],
    });
    rpc.mockClear();
    for (const wrong of [[], null, Array(101).fill(row), [{ ...row, isYearly: "yes" }], [3]])
      expect((await keyed(addCompanyHolidays, "test")(wrong as never)).ok).toBe(false);
    expect((await keyed(removeCompanyHoliday, "test")({ holidayId: "x" })).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("refuses when nobody is signed in", async () => {
    signedIn = false;
    expect(await keyed(removeHoliday, "test")({ branchId: BRANCH, holidayId: BRANCH })).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("passes the database's refusal back as a language key", async () => {
    rpc.mockResolvedValueOnce({
      data: null,
      error: { hint: "holiday_exists", code: "23514" },
    } as never);
    expect(
      await keyed(addHoliday, "test")({ branchId: BRANCH, on: "2031-02-03", name: "Festival" }),
    ).toEqual({
      ok: false,
      errors: ["holiday_exists"],
    });
  });
});
