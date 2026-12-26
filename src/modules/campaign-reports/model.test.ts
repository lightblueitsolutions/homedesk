import { describe, expect, it } from "vitest";
import {
  isDay,
  parseCampaigns,
  parseFilters,
  parsePoints,
  parseVouchers,
  quickRanges,
  reportHref,
} from "./model";

const baseJson = {
  from: "2026-10-26",
  to: "2026-11-24",
  today: "2026-11-24",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  branch_id: null,
  branches: [{ id: "b1", name: "Clinic", type_label: "Clinic" }],
  can_export: true,
  server_time: "2026-11-24T01:00:00Z",
};

describe("reading what the database sent", () => {
  it("turns numbers sent as text into numbers and fills missing parts with zeros", () => {
    const r = parsePoints({
      ...baseJson,
      has_data: true,
      totals: { issued: "180.50", balance: 12 },
      rows: [{ id: "b1", name: "Clinic", type_label: "Clinic", issued: "7" }],
      months: [],
      expiring: { d30: { points: "60", customers: 1 } },
    });
    expect(r?.totals.issued).toBe(180.5);
    expect(r?.totals.redeemed).toBe(0);
    expect(r?.rows[0]?.issued).toBe(7);
    expect(r?.expiring.d30.points).toBe(60);
    expect(r?.expiring.d90).toEqual({ points: 0, customers: 0 });
    expect(r?.can_export).toBe(true);
  });

  it("gives nothing for an answer without a period (a refusal, or a broken read)", () => {
    expect(parsePoints(null)).toBeNull();
    expect(parseVouchers({})).toBeNull();
    expect(parseCampaigns("nope")).toBeNull();
  });

  it("does not let can_export be anything but a true", () => {
    expect(parsePoints({ ...baseJson, can_export: "true" })?.can_export).toBe(false);
  });

  it("reads vouchers, with a missing budget as null", () => {
    const r = parseVouchers({
      ...baseJson,
      has_data: true,
      totals: { net_uses: 3 },
      rows: [
        {
          id: "v1",
          name: "Spring",
          kind: "percent_off",
          net_uses: 2,
          budget_amount: null,
          codes_made: 4,
          codes_used: 1,
        },
      ],
    });
    expect(r?.rows[0]?.budget_amount).toBeNull();
    expect(r?.rows[0]?.codes_made).toBe(4);
  });

  it("reads campaigns with the three parts", () => {
    const r = parseCampaigns({
      ...baseJson,
      offers: { has_data: false, rows: [], totals: {} },
      lead_campaigns: {
        has_data: true,
        rows: [{ name: "Diwali", leads: 4, conversion_percent: 50 }],
        totals: { leads: 4 },
      },
      referrals: { has_data: true, total: 2, reward_points: "100" },
    });
    expect(r?.offers.has_data).toBe(false);
    expect(r?.lead_campaigns.rows[0]?.conversion_percent).toBe(50);
    expect(r?.referrals.reward_points).toBe(100);
  });
});

describe("filters and links", () => {
  it("ignores anything that is not a real day or a real id", () => {
    expect(parseFilters({ from: "2026-02-30", to: "yesterday", b: "not-an-id" })).toEqual({
      from: null,
      to: null,
      branchId: null,
    });
    expect(
      parseFilters({
        from: "2026-11-01",
        to: "2026-11-24",
        b: "d1b00000-0000-4000-8000-000000000001",
      }),
    ).toEqual({
      from: "2026-11-01",
      to: "2026-11-24",
      branchId: "d1b00000-0000-4000-8000-000000000001",
    });
    // Every location of one type, named as on the other report pages.
    expect(parseFilters({ b: "type:Clinic" })).toMatchObject({
      branchId: null,
      typeLabel: "Clinic",
    });
    expect(parseFilters({ b: `type:${"x".repeat(81)}` }).typeLabel).toBeUndefined();
    expect(parseFilters({ p: "3", lp: "0" })).toMatchObject({ page: 3, leadPage: undefined });
    expect(isDay("2026-11-24")).toBe(true);
    expect(isDay("2026-13-01")).toBe(false);
  });

  it("builds addresses that keep the period and location", () => {
    const f = {
      from: "2026-11-01",
      to: "2026-11-24",
      branchId: "d1b00000-0000-4000-8000-000000000001",
    };
    expect(reportHref("/reports/points", f)).toBe(
      "/reports/points?from=2026-11-01&to=2026-11-24&b=d1b00000-0000-4000-8000-000000000001",
    );
    expect(
      reportHref("/reports/points", { ...f, branchId: null, typeLabel: "Collection centre" }),
    ).toBe("/reports/points?from=2026-11-01&to=2026-11-24&b=type%3ACollection+centre");
    expect(reportHref("/reports/points", { from: null, to: null, branchId: null })).toBe(
      "/reports/points",
    );
  });

  it("makes quick ranges that all end today", () => {
    const r = quickRanges("2026-11-24");
    expect(r.every((x) => x.to === "2026-11-24")).toBe(true);
    expect(r.find((x) => x.key === "thisMonth")?.from).toBe("2026-11-01");
    expect(r.find((x) => x.key === "last30")?.from).toBe("2026-10-26");
  });
});
