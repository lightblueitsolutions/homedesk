import { describe, expect, it } from "vitest";
import {
  cleanVoucherCode,
  couponCsv,
  describeVoucher,
  isoToLocal,
  localToIso,
  parseMobiles,
  parseOptionalAmount,
  parseOptionalCount,
  voucherErrorKeys,
} from "./model";

describe("vouchers model", () => {
  it("reads optional amounts and counts: blank means no limit", () => {
    expect(parseOptionalAmount("")).toBe("");
    expect(parseOptionalAmount("1,000")).toBe("1000");
    expect(parseOptionalAmount("0")).toBeNull();
    expect(parseOptionalCount(" ")).toBe("");
    expect(parseOptionalCount("3")).toBe("3");
    for (const bad of ["0", "1.5", "-2", "abc"]) expect(parseOptionalCount(bad)).toBeNull();
  });

  it("keeps typed codes in capitals and refuses odd characters", () => {
    expect(cleanVoucherCode(" diwali-100 ")).toBe("DIWALI-100");
    for (const bad of ["ab", "a b c", "₹100", ""]) expect(cleanVoucherCode(bad)).toBeNull();
  });

  it("reads named customers' mobile numbers, one per line or with commas", () => {
    expect(parseMobiles("9811100001\n+91 98111 00002, 9811100001")).toEqual([
      "+919811100001",
      "+919811100002",
    ]);
    expect(parseMobiles("+44 7911 123456\n501234567", "+971")).toEqual([
      "+447911123456",
      "+971501234567",
    ]);
    expect(parseMobiles("12345")).toBeNull();
    expect(parseMobiles("")).toEqual([]);
  });

  it("reads dates in the company's time zone, both ways", () => {
    expect(localToIso("2026-12-05T17:00", "Asia/Kolkata")).toBe("2026-12-05T11:30:00.000Z");
    expect(isoToLocal("2026-12-05T11:30:00.000Z", "Asia/Kolkata")).toBe("2026-12-05T17:00");
    // The evening before a clock change is a real time (audit review, 25 Dec 2026).
    expect(localToIso("2026-10-03T23:59", "Australia/Sydney")).toBe("2026-10-03T13:59:00.000Z");
    expect(localToIso("2026-09-26T23:59", "Pacific/Auckland")).toBe("2026-09-26T11:59:00.000Z");
    expect(localToIso("2026-02-30T10:00", "Asia/Kolkata")).toBeNull();
    expect(localToIso("tomorrow", "Asia/Kolkata")).toBeNull();
  });

  it("maps the database's refusals to language keys", () => {
    expect(voucherErrorKeys({ hint: "voucher_budget_used_up", code: "P0001" })).toEqual([
      "voucher_budget_used_up",
    ]);
    expect(voucherErrorKeys({ hint: "something_else", code: "42501" })).toEqual(["not_allowed"]);
    expect(voucherErrorKeys({ code: "P0002" })).toEqual(["not_found"]);
    expect(voucherErrorKeys(null)).toEqual(["failed"]);
  });

  it("says what a voucher gives in words", () => {
    const money = (n: number) => `₹${n}`;
    const t = (k: string, v?: Record<string, string>) => `${k}${v ? JSON.stringify(v) : ""}`;
    expect(describeVoucher({ kind: "percent_off", value: 10, max_discount: 50 }, money, t)).toBe(
      'vouchers.describe.percentMax{"pct":"10%","max":"₹50"}',
    );
    expect(describeVoucher({ kind: "flat_off", value: 300, max_discount: null }, money, t)).toBe(
      'vouchers.describe.flat{"amount":"₹300"}',
    );
  });

  it("writes coupon codes as a CSV file", () => {
    expect(
      couponCsv([
        { code: "ABCD2345", used_at: null },
        { code: "WXYZ6789", used_at: "2026-11-23T10:00:00Z" },
      ]),
    ).toBe("code,used\r\nABCD2345,no\r\nWXYZ6789,yes\r\n");
  });
});
