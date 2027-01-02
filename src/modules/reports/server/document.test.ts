import { describe, expect, it } from "vitest";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { buildDocument, type FileStart } from "./document";

const start = (over: Partial<FileStart> = {}): FileStart => ({
  id: "f",
  tenant_id: "t",
  key: "collections",
  format: "csv",
  as_of: "2026-12-24T06:00:00Z",
  own_name: null,
  company: "Demo Healthcare",
  asked_by: "Asha",
  date_kind: "range",
  settings: {
    currency_code: "INR",
    time_zone: "Asia/Kolkata",
    date_format: "D MMM YYYY",
    time_format: "12h",
    number_format: "indian",
    branch_label_singular: "Store",
    branch_label_plural: "Stores",
    branch_head_label: "Store head",
    customer_label_singular: "Client",
    customer_label_plural: "Clients",
  },
  filters: {
    from: "2026-12-01",
    to: "2026-12-24",
    branches: ["Central", "North"],
    modes: ["Cash"],
  },
  sections: [
    {
      columns: [
        { key: "branch", type: "branch" },
        { key: "net", type: "money" },
      ],
      totals: { net: 30 },
      count: 3,
      chunks: 2,
    },
  ],
  ...over,
});
const formats = bindFormats(FALLBACK_REGIONAL);
const chunks = async (_s: number, c: number) =>
  c === 0
    ? [
        ["Central", 10],
        ["North", "15.00"],
      ]
    : [["Central", 5]];
async function rows(d: ReturnType<typeof buildDocument>, i = 0) {
  const out: unknown[] = [];
  for await (const piece of d.sections[i]!.rows) out.push(...piece);
  return out;
}

describe("what stands on top of a file", () => {
  it("names the company, the report, the days, the filters, who asked and when", () => {
    const d = buildDocument(start(), chunks, formats);
    expect(d.company).toBe("Demo Healthcare");
    expect(d.title).toBe("Collections");
    expect(d.lines).toEqual([
      "1 Dec 2026 to 24 Dec 2026",
      "Stores: Central, North",
      "Payment mode: Cash",
      "Made on 24 Dec 2026, 11:30 AM (Asia/Kolkata) by Asha",
    ]);
    expect(d.note).toContain("Tips are never part of");
  });
  it("names the company's time zone, whichever it is", () => {
    const dubai = bindFormats({ ...FALLBACK_REGIONAL, timeZone: "Asia/Dubai" });
    const asked = buildDocument(start(), chunks, dubai);
    expect(asked.lines.at(-1)).toBe("Made on 24 Dec 2026, 10:00 AM (Asia/Dubai) by Asha");
    const own = buildDocument(start({ asked_by: null }), chunks, dubai);
    expect(own.lines.at(-1)).toBe("Made on 24 Dec 2026, 10:00 AM (Asia/Dubai)");
  });
  it("says which type was counted when no place was chosen", () => {
    const d = buildDocument(
      start({ filters: { from: "2026-12-01", to: "2026-12-24", type_label: "Kiosk" } }),
      chunks,
      formats,
    );
    expect(d.lines[1]).toBe("Stores: All Kiosk");
  });
  it("uses the company's words in the columns", async () => {
    const d = buildDocument(start(), chunks, formats);
    expect(d.sections[0]!.columns).toEqual([
      { label: "Store", type: "text" },
      { label: "Received", type: "money" },
    ]);
    expect(d.sections[0]!.totals).toEqual([null, 30]);
    expect(await rows(d)).toEqual([
      ["Central", 10],
      ["North", "15.00"],
      ["Central", 5],
    ]);
  });
  it("carries an own report's name", () => {
    const d = buildDocument(
      start({ key: "own_report", base: "jobs", own_name: "=My week" }),
      chunks,
      formats,
    );
    expect(d.title).toBe("=My week");
    expect(d.note).toBe("One row for each order entered in these days.");
  });
  it("shows one day, a moment, or all time as such", () => {
    const first = (o: Partial<FileStart>) => buildDocument(start(o), chunks, formats).lines[0];
    expect(first({ date_kind: "day", filters: { from: "2026-12-24", to: "2026-12-24" } })).toBe(
      "24 Dec 2026",
    );
    expect(first({ date_kind: "now", filters: { from: "2026-12-24", to: "2026-12-24" } })).toBe(
      "As of 24 Dec 2026",
    );
    expect(buildDocument(start({ date_kind: "now" }), chunks, formats).words.empty).toBe(
      "Nothing at this moment.",
    );
    expect(buildDocument(start(), chunks, formats).words.empty).toBe("Nothing in this period.");
    expect(first({ filters: { from: "2000-01-01", to: "2026-12-24" } })).toBe(
      "All time up to 24 Dec 2026",
    );
  });
  it("says so when a piece of the report is missing", async () => {
    const d = buildDocument(start(), async (_s, c) => (c ? null : [["Central", 1]]), formats);
    await expect(rows(d)).rejects.toThrow("rows_missing");
  });
});

describe("the points, offer and campaign reports", () => {
  const base = {
    from: "2026-12-01",
    to: "2026-12-24",
    today: "2026-12-24",
    currency: "INR",
    time_zone: "Asia/Kolkata",
  };
  it("become tables with totals", async () => {
    const d = buildDocument(
      start({
        key: "points",
        sections: undefined,
        payload: {
          ...base,
          totals: { issued: 30, redeemed: 5, expired: 0, reversed: 0, balance: 25 },
          rows: [
            { name: "Central", issued: 30, redeemed: 5, expired: 0, reversed: 0, balance: 25 },
          ],
          months: [{ month: "2026-12", issued: 30, redeemed: 5, expired: 0, reversed: 0 }],
          expiring: { d30: { points: 3, customers: 1 } },
        },
      }),
      chunks,
      formats,
    );
    expect(d.sections).toHaveLength(3);
    expect(await rows(d)).toEqual([["Central", 30, 5, 0, 0, 25]]);
    expect(d.sections[0]!.totals).toEqual([null, 30, 5, 0, 0, 25]);
    expect(await rows(d, 1)).toEqual([["2026-12", 30, 5, 0, 0]]);
  });
  const points = (over: object) => ({
    ...base,
    totals: { issued: 30, redeemed: 5, expired: 0, reversed: 0, balance: 25 },
    rows: [],
    months: [],
    expiring: {},
    type_label: "Kiosk",
    branches: [
      { id: "b1", name: "Central", type_label: "Kiosk" },
      { id: "b2", name: "North", type_label: "Kiosk" },
    ],
    ...over,
  });
  const filters = { from: "2026-12-01", to: "2026-12-24" };
  it("name what they counted, also when nobody chose a place", () => {
    const line = (over: object, f: object = {}) =>
      buildDocument(
        start({
          key: "points",
          sections: undefined,
          filters: { ...filters, ...f },
          payload: points(over),
        }),
        chunks,
        formats,
      ).lines[1];
    expect(line({})).toBe("Stores: All Kiosk");
    expect(line({ branch_id: "b2" })).toBe("Store: North");
    expect(line({ branch_id: "b1" }, { branches: ["Central"] })).toBe("Store: Central");
  });
  it("show the points of one place to a person who may not compare places", async () => {
    const d = buildDocument(
      start({
        key: "points",
        sections: undefined,
        filters,
        payload: points({ branch_id: "b1", has_data: true }),
      }),
      chunks,
      formats,
    );
    expect(await rows(d)).toEqual([["Central", 30, 5, 0, 0, 25]]);
    expect(d.sections[0]!.count).toBe(1);
    const none = buildDocument(
      start({
        key: "points",
        sections: undefined,
        filters,
        payload: points({ branch_id: "b1", has_data: false }),
      }),
      chunks,
      formats,
    );
    expect(none.sections[0]!.count).toBe(0);
  });
  it("hold every offer, however many there are", async () => {
    const offers = Array.from({ length: 1200 }, (_, i) => ({
      name: `Offer ${i}`,
      kind: "flat_off",
    }));
    const d = buildDocument(
      start({
        key: "vouchers",
        sections: undefined,
        payload: { ...base, totals: {}, rows: offers },
      }),
      chunks,
      formats,
    );
    expect(d.note).toContain("Discount to date and codes count every store");
    expect(await rows(d, 0)).toHaveLength(1200);
    expect(d.sections[0]!.count).toBe(1200);
  });
  it("hold offers, lead campaigns and referrals", async () => {
    const d = buildDocument(
      start({
        key: "campaigns",
        sections: undefined,
        payload: {
          ...base,
          offers: { rows: [], totals: {} },
          lead_campaigns: {
            rows: [
              {
                name: "=Diwali",
                leads: 2,
                converted: 1,
                open: 1,
                closed: 0,
                sales: 700,
                conversion_percent: 50,
              },
            ],
            totals: { leads: 2, converted: 1, sales: 700 },
          },
          referrals: { total: 1, sales: 250.5, reward_points: 12.5 },
        },
      }),
      chunks,
      formats,
    );
    expect(d.sections.map((s) => s.count)).toEqual([0, 1, 1]);
    expect(await rows(d, 1)).toEqual([["=Diwali", 2, 1, 1, 0, 50, 700]]);
    // One row, so the sales are an amount and the points are points.
    expect(await rows(d, 2)).toEqual([[1, 0, 0, 0, 0, 0, 250.5, 12.5]]);
    expect(d.sections[2]!.columns.map((c) => c.type).slice(-2)).toEqual(["money", "decimal"]);
  });
});
