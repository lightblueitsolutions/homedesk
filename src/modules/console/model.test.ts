import { describe, expect, it } from "vitest";
import {
  companyOrigin,
  consoleOrigin,
  dayText,
  daysLeft,
  money,
  newBackupCodes,
  normaliseCode,
  termLength,
  momentText,
} from "./model";

describe("console dates and terms (standard 8.1 §24.6)", () => {
  it("writes a day without moving it between time zones", () => {
    expect(dayText("2027-01-05")).toBe("5 Jan 2027");
    expect(dayText(null)).toBeNull();
  });

  it("shows a day it cannot read as it is, and never fails", () => {
    expect(dayText("infinity")).toBe("infinity");
    expect(dayText("20260-12-01")).toBe("20260-12-01");
    expect(momentText("infinity")).toBe("infinity");
  });

  it.each([
    ["2026-04-01", "2027-03-31", { months: 12 }],
    ["2026-01-31", "2026-02-27", { days: 28 }],
    ["2026-01-15", "2026-02-14", { months: 1 }],
    ["2024-02-29", "2025-02-27", { days: 365 }],
    ["2026-01-01", "2026-01-01", { days: 1 }],
    ["2026-01-01", "2027-12-31", { months: 24 }],
  ])("length of %s to %s", (from, to, want) => {
    expect(termLength(from, to)).toEqual(want);
  });

  it("counts days left from the company's own today", () => {
    expect(daysLeft("2026-12-31", "2026-12-01")).toBe(30);
    expect(daysLeft("2026-12-01", "2026-12-01")).toBe(0);
    expect(daysLeft("2026-11-30", "2026-12-01")).toBe(-1);
  });

  it("shows money with its currency, and never rounds a small price away", () => {
    expect(money("1500.00", "INR")).toBe("INR 1,500.00");
    expect(money("0.1875", "INR")).toBe("INR 0.1875");
    expect(money(null, "INR")).toBeNull();
  });
});

describe("backup codes (§24.4: 10 codes)", () => {
  it("makes ten different codes a person can copy by hand", () => {
    const codes = newBackupCodes();
    expect(new Set(codes).size).toBe(10);
    for (const c of codes) expect(c).toMatch(/^[a-hjkmnp-z2-9]{5}-[a-hjkmnp-z2-9]{5}$/);
  });

  it("reads a code typed with spaces, capitals or no dash the same way", () => {
    expect(normaliseCode(" ABCDE fghjk ")).toBe("abcdefghjk");
    expect(normaliseCode("abcde-fghjk")).toBe("abcdefghjk");
    expect(normaliseCode("123 456")).toBe("123456");
  });
});

describe("addresses in emails and links", () => {
  it("the console's address comes from the company site's", () => {
    expect(consoleOrigin("https://www.homedesk.in")).toBe(
      "https://product.admin.console.homedesk.in",
    );
    expect(consoleOrigin("https://homedesk.in/x")).toBe(
      "https://product.admin.console.homedesk.in",
    );
    expect(consoleOrigin("http://localhost:3100")).toBe(
      "http://product.admin.console.localhost:3100",
    );
    expect(consoleOrigin("https://product.admin.console.homedesk.in")).toBe(
      "https://product.admin.console.homedesk.in",
    );
  });

  it("a company's one-time link never points at the console", () => {
    expect(
      companyOrigin("https://www.homedesk.in", "https://product.admin.console.homedesk.in"),
    ).toBe("https://www.homedesk.in");
    expect(companyOrigin(undefined, "http://product.admin.console.localhost:3100")).toBe(
      "http://localhost:3100",
    );
    expect(companyOrigin("not a url", "https://product.admin.console.homedesk.in")).toBe(
      "https://homedesk.in",
    );
  });
});

describe("times", () => {
  it("say their day, the clock and that they are UTC, whatever the computer's own zone", () => {
    expect(momentText("2026-12-26T01:02:03+00:00")).toBe("26 Dec 2026, 01:02 UTC");
    expect(momentText("2026-12-26T01:02:03+05:30")).toBe("25 Dec 2026, 19:32 UTC");
  });
});
