import { describe, expect, it, vi } from "vitest";
import {
  cleanCode,
  difference,
  errorKeysFrom,
  formatMoney,
  isDay,
  openDayClose,
  parseAmount,
  secondsLeft,
  statementTotals,
  type DayClosePreview,
  type DeskStatement,
} from "./model";

describe("money helpers", () => {
  it("accepts amounts the database accepts and nothing else", () => {
    expect(parseAmount("250")).toBe("250");
    expect(parseAmount(" 1,250.50 ")).toBe("1250.50");
    expect(parseAmount("0.01")).toBe("0.01");
    expect(parseAmount("0")).toBeNull();
    expect(parseAmount("-5")).toBeNull();
    expect(parseAmount("1.234")).toBeNull();
    expect(parseAmount("1e5")).toBeNull();
    expect(parseAmount("1234567890")).toBeNull();
    expect(parseAmount("")).toBeNull();
  });

  it("turns database refusals into known keys only", () => {
    expect(errorKeysFrom({ hint: "more_than_due" })).toEqual(["more_than_due"]);
    expect(errorKeysFrom({ hint: "not_a_money_key,more_than_due" })).toEqual(["more_than_due"]);
    expect(errorKeysFrom({ hint: "something new", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: null, code: "XX000" })).toEqual(["failed"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });

  it("shows money in the company currency with two decimals", () => {
    expect(formatMoney(1250, "INR")).toBe("₹1,250.00");
    expect(formatMoney("125000.5", "INR")).toBe("₹1,25,000.50");
    expect(formatMoney(-20, "INR")).toBe("-₹20.00");
    expect(formatMoney(5, "USD")).toBe("$5.00");
  });

  it("counts the code's seconds by the server clock and never below zero", () => {
    expect(secondsLeft("2026-11-22T10:02:00Z", Date.parse("2026-11-22T10:00:30Z"))).toBe(90);
    expect(secondsLeft("2026-11-22T10:02:00Z", Date.parse("2026-11-22T10:03:00Z"))).toBe(0);
  });

  it("keeps a typed code to 6 digits", () => {
    expect(cleanCode("12 34-5678")).toBe("123456");
    expect(cleanCode("abc")).toBe("");
  });

  it("checks days and rounds differences to paise", () => {
    expect(isDay("2026-11-22")).toBe(true);
    expect(isDay("2026-13-40")).toBe(false);
    expect(isDay("22/11/2026")).toBe(false);
    expect(difference(999.9, 1000)).toBe(-0.1);
    expect(difference(0.3, 0.1)).toBe(0.2);
  });

  it("adds up a desk statement (reverse entries count against it)", () => {
    const s: DeskStatement = {
      staff_id: "x",
      name: "Desk",
      day: "2026-11-22",
      staff_options: null,
      received: [
        {
          id: "1",
          kind: "staff",
          amount: 400,
          signed_amount: 400,
          from_name: "A",
          is_driver_unverified: false,
          branch_name: "Main",
          reason: null,
          at: "",
        },
        {
          id: "2",
          kind: "reverse",
          amount: 50,
          signed_amount: -50,
          from_name: "A",
          is_driver_unverified: false,
          branch_name: "Main",
          reason: "x",
          at: "",
        },
      ],
      collected: [
        { mode_id: "c", mode_name: "Cash", is_cash_like: true, amount: 100, count: 1 },
        { mode_id: "u", mode_name: "UPI", is_cash_like: false, amount: 300, count: 2 },
      ],
    };
    expect(statementTotals(s)).toEqual({ received: 350, deskCash: 100, deskOther: 300 });
  });
});

describe("the day the close page opens on (DL-5711)", () => {
  const at = (day: string, openDay: string) =>
    ({ day, open_day: openDay, today: "2026-11-22" }) as DayClosePreview;

  it("opens on today when today is closed, not on tomorrow", async () => {
    const read = vi.fn(async (day: string | null) => at(day ?? "2026-11-23", "2026-11-23"));
    expect((await openDayClose(read, null))?.day).toBe("2026-11-22");
    expect(read.mock.calls).toEqual([[null], ["2026-11-22"]]);
  });

  it("asks once when today is open, or a day was chosen", async () => {
    const read = vi.fn(async (day: string | null) => at(day ?? "2026-11-22", "2026-11-22"));
    expect((await openDayClose(read, null))?.day).toBe("2026-11-22");
    expect((await openDayClose(read, "2026-11-20"))?.day).toBe("2026-11-20");
    expect(read).toHaveBeenCalledTimes(2);
  });

  it("shows nothing when the closed day could not be read", async () => {
    const read = vi.fn(async (day: string | null) => (day ? null : at("2026-11-23", "2026-11-23")));
    expect(await openDayClose(read, null)).toBeNull();
    expect(await openDayClose(async () => null, null)).toBeNull();
  });
});
