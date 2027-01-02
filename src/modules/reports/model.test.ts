import { readFileSync, readdirSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { en } from "@/locales/en/index.generated";
import { SAMPLE_FORMATS as f } from "./files/sample";
import {
  cleanFilters,
  columnLabel,
  customerWords,
  errorFrom,
  fileName,
  filtersFromQuery,
  hrefWith,
  pageFromQuery,
  reportAbout,
  reportTitle,
  showValue,
  toCell,
  totalCells,
  valueType,
} from "./model";

const w = customerWords("Client", "Clients");
const id = "d1a00000-0000-4000-8000-000000000001";
const sql = readdirSync("supabase/migrations")
  .filter((x) => /^\d+_(m5_report|m10_leads_list)/.test(x))
  .map((x) => readFileSync(`supabase/migrations/${x}`, "utf8"))
  .join("\n");

describe("the words of the reports", () => {
  it("has a name and one line for every report the database knows", () => {
    // ('job_sheet', 10, 'orders', ...): the rows of app.reports.
    const keys = [
      ...sql.matchAll(
        /^\s*\('([a-z0-9_]+)', \d+, '(?:orders|money|customers|leads|staff|loyalty)'/gm,
      ),
    ]
      .map((m) => m[1]!)
      .filter((k) => !k.startsWith("base_"));
    expect(keys.length).toBeGreaterThanOrEqual(26);
    for (const k of keys) {
      expect(Object.keys(en.reports.list)).toContain(k);
      expect(reportTitle(k, w)).not.toMatch(/reports\.|[{}]/);
      expect(reportAbout(k, w)).not.toMatch(/reports\.|[{}]/);
    }
  });

  it("has a word for every column and every choice", () => {
    const columns = [
      ...sql.matchAll(
        /^\s*\('[a-z0-9_]+', \d+, '([a-z0-9_]+)', '(text|int|heat|decimal|money|percent|date|datetime|month|duration|choices?|order|branch|name|person|people|customer|phone)', '.*?', (null|'[a-z_]+')/gm,
      ),
    ];
    expect(columns.length).toBeGreaterThan(150);
    for (const m of columns) {
      expect(columnLabel({ key: m[1]! }, w), m[1]).not.toMatch(/reports\.|[{}]/);
      const choice = m[3]!.replace(/'/g, "");
      if (/^choices?$/.test(m[2]!)) expect(Object.keys(en.reports.choices)).toContain(choice);
    }
  });

  it("says where a lead stands in the words of the page All leads (DL-6422)", () => {
    expect(en.reports.choices.lead_status).toEqual(en.leads.status);
  });

  it("uses the company's own word for a customer", () => {
    expect(columnLabel({ key: "customer" }, w)).toBe("Client");
    expect(reportTitle("customers_new_returning", w)).toBe("New and returning clients");
  });
});

describe("a value on the screen and in a file", () => {
  it("is the same value, written for each", () => {
    const money = { key: "sales", type: "money" };
    expect(toCell("1250.50", money, w)).toBe("1250.50");
    expect(showValue("1250.50", money, f, w)).toBe("₹1,250.50");
    expect(showValue(0, money, f, w)).toBe("₹0.00");
    expect(showValue(null, money, f, w)).toBe("");
    expect(showValue(66.666, { key: "rate", type: "percent" }, f, w)).toBe("66.7%");
    expect(showValue(11100, { key: "late_seconds", type: "duration" }, f, w)).toBe("3 h 05 min");
    expect(showValue("2026-12", { key: "month", type: "month" }, f, w)).toBe("Dec 2026");
    expect(valueType("customer")).toBe("text");
  });

  it("shows chosen words, a company's own reason as it is, and a hidden colleague as such", () => {
    const reason = { key: "reason", type: "choice", choice: "cancel_reason" };
    expect(toCell("customer_cancelled", reason, w)).toBe("Client cancelled");
    expect(toCell("Changed the mind", reason, w)).toBe("Changed the mind");
    expect(
      toCell("not_completed,not_dispatched", { key: "what", type: "choices", choice: "late" }, w),
    ).toBe("Not finished in time, Not sent out in time");
    expect(toCell("", { key: "by", type: "person" }, w)).toBe("A colleague you may not see");
    expect(toCell(null, { key: "by", type: "person" }, w)).toBeNull();
  });

  it("says for each of several people whether they may be seen", () => {
    const people = { key: "driver", type: "people" };
    expect(toCell(["Asha", "", "Biju"], people, w)).toBe("Asha, A colleague you may not see, Biju");
    expect(toCell([], people, w)).toBeNull();
    expect(showValue([""], people, f, w)).toBe("A colleague you may not see");
  });

  it("leaves a hidden phone number hidden", () => {
    const phone = { key: "phone", type: "phone" };
    expect(toCell("•••• 9501", phone, w)).toBe("•••• 9501");
    expect(String(toCell("+919700009501", phone, w)).replace(/\s/g, "")).toBe("+919700009501");
  });

  it("puts the totals under their columns", () => {
    const columns = [
      { key: "branch", type: "branch" },
      { key: "orders", type: "int" },
    ];
    expect(totalCells(columns, { orders: 3 })).toEqual([null, 3]);
    expect(totalCells(columns, {})).toBeNull();
  });
});

describe("the choices of a page", () => {
  it("keeps real days and ids and leaves the rest out", () => {
    expect(
      filtersFromQuery({ from: "2026-12-01", to: "2026-02-31", b: id, w: "x", p: id, page: "3" }),
    ).toEqual({ from: "2026-12-01", branch_id: id, staff_id: id });
    expect(filtersFromQuery({ b: "type:Lab", period: "last_7", from: "2026-12-01" })).toEqual({
      type_label: "Lab",
      period: "last_7",
    });
    expect(filtersFromQuery({ period: "forever" })).toEqual({});
    expect(filtersFromQuery({ period: "this_financial_year" })).toEqual({
      period: "this_financial_year",
    });
  });
  it("gives the same choices back from its own address", () => {
    const chosen = {
      from: "2026-12-01",
      to: "2026-12-24",
      type_label: "Lab & store",
      workspace_ids: [id],
      staff_id: id,
    };
    const q = Object.fromEntries(
      new URL(hrefWith("http://x/reports/leads", chosen, 4)).searchParams,
    );
    expect(filtersFromQuery(q)).toEqual(chosen);
    expect(pageFromQuery(q)).toBe(4);
    expect(pageFromQuery({ page: "-1" })).toBe(1);
  });
  it("refuses a wrong choice from a browser instead of leaving it out", () => {
    expect(cleanFilters({ branch_id: id, period: "all", extra: 1 })).toEqual({
      branch_id: id,
      period: "all",
    });
    expect(cleanFilters({ branch_id: "all" })).toBeNull();
    expect(cleanFilters({ workspace_ids: [id, 5] })).toBeNull();
    expect(cleanFilters({ from: "yesterday" })).toBeNull();
    expect(cleanFilters("x")).toBeNull();
    // "Everyone" and "All workspaces" beat what a report of one's own keeps.
    expect(cleanFilters({ workspace_ids: [], staff_id: "" })).toEqual({
      workspace_ids: [],
      staff_id: "",
    });
    expect(cleanFilters(null)).toEqual({});
  });
});

describe("everything, said in words", () => {
  it("goes into the address and back", () => {
    const f = { workspace_ids: [], staff_id: "" };
    expect(hrefWith("/reports/own/x", f)).toBe("/reports/own/x?w=all&p=all");
    expect(filtersFromQuery({ w: "all", p: "all" })).toEqual(f);
  });
});

describe("a file", () => {
  it("is named after the report and its days, in any script", () => {
    expect(fileName("Pay Later dues", "2026-12-24", "2026-12-24", "pdf")).toBe(
      "pay-later-dues-2026-12-24.pdf",
    );
    expect(fileName("അനിൽ / week", "2026-12-01", "2026-12-24", "csv")).toBe(
      "അനിൽ-week-2026-12-01-to-2026-12-24.csv",
    );
    // All time starts on a day before HomeDesk; that day says nothing in a name.
    expect(fileName("Orders", "2000-01-01", "2026-12-24", "csv")).toBe(
      "orders-up-to-2026-12-24.csv",
    );
    expect(fileName("///", null, null, "xlsx")).toBe("report.xlsx");
  });
  it("says why it was refused", () => {
    expect(errorFrom({ hint: "too_many" })).toBe("too_many");
    expect(errorFrom({ code: "42501" })).toBe("not_allowed");
    expect(errorFrom({ hint: "something" })).toBe("failed");
    expect(errorFrom(null)).toBe("failed");
  });
});
