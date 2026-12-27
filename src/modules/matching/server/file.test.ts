import { describe, expect, it } from "vitest";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { writeCsv } from "@/modules/reports/files/csv";
import type { ResultKind, ResultRow, Upload } from "../model";
import { resultDocument } from "./file";

const formats = bindFormats(FALLBACK_REGIONAL);
const words = { branch: "Shop", branches: "Shops", head: "Head" };
const upload: Upload = {
  id: "r1",
  branch_id: "b1",
  branch_name: "North",
  file_name: "april.csv",
  compared_from: "2026-04-01",
  compared_to: "2026-04-30",
  row_count: 6,
  matched_count: 1,
  amount_differs_count: 1,
  billing_only_count: 1,
  homedesk_only_count: 0,
  duplicate_count: 1,
  unreadable_count: 1,
  outside_count: 2,
  withdrawn_count: 0,
  matched_total: "30.00",
  differs_billing_total: "110.00",
  differs_homedesk_total: "100.10",
  billing_only_total: "50.00",
  homedesk_only_total: "0.00",
  duplicate_total: "20.00",
  created_at: "2026-05-02T04:30:00Z",
  made_by: "Person One",
};
const row = (over: Partial<ResultRow>): ResultRow => ({
  id: "x",
  result: "matched",
  invoice_number: "S-1",
  homedesk_number: "S-1",
  file_row_number: 4,
  file_lines: [4],
  billing_amount: "30.00",
  billing_on: "2026-04-02",
  homedesk_amount: "30.00",
  orders: [{ id: "o1", number: "PD-1", amount: "30.00", cancelled: false }],
  problem: null,
  hint: null,
  hint_value: null,
  ...over,
});
const none = { orders: [], homedesk_amount: null, homedesk_number: null };
const rows: Partial<Record<ResultKind, ResultRow[]>> = {
  matched: [row({})],
  amount_differs: [
    row({
      invoice_number: "S 2",
      homedesk_number: "S-2",
      billing_amount: "110.00",
      homedesk_amount: "100.10",
      orders: [
        { id: "o1", number: "PD-2", amount: "60.10", cancelled: false },
        { id: "o2", number: "PD-3", amount: "40.00", cancelled: true },
      ],
    }),
  ],
  billing_only: [
    row({ ...none, invoice_number: "=1+1", billing_amount: "50.00", hint: "other_location" }),
  ],
  duplicate: [row({ invoice_number: "S-5", billing_amount: "20.00", file_lines: [7, 8] })],
  unreadable: [
    row({ ...none, invoice_number: "S-6", billing_amount: null, problem: "amount_unreadable" }),
  ],
};
const from = { company: "Made Up Services", by: "Person Two", at: "2026-05-03T04:30:00Z", words };

async function csv(read: (kind: ResultKind, piece: number) => Promise<ResultRow[]>, u = upload) {
  const parts: Uint8Array[] = [];
  await writeCsv(resultDocument(u, read, formats, from), formats, (b) => void parts.push(b));
  return Buffer.concat(parts).toString("utf8");
}

describe("the file of a saved result", () => {
  it("adds up the difference without a computer's remainder", () => {
    const doc = resultDocument(upload, async () => [], formats, from);
    const part = doc.sections.find((s) => s.columns.some((c) => c.label === "Difference"))!;
    expect(part.totals![part.columns.findIndex((c) => c.label === "Difference")]).toBe(9.9);
  });

  it("holds the facts, the count and money of every kind, and every line", async () => {
    const text = await csv(async (kind) => rows[kind] ?? []);
    for (const part of [
      "Made Up Services",
      "Bill matching",
      "Shop: North",
      "april.csv",
      "2 lines of the file outside these dates were left out.",
      "Person Two",
      "(Asia/Kolkata) by Person Two",
      "Only in HomeDesk,0",
      "Could not be read,1",
      "S 2,S-2,",
      '"PD-2, PD-3 (cancelled)"',
      "9.90",
      '"7, 8"',
      "The amount cannot be read",
      "HomeDesk has this number in another shop.",
    ])
      expect(text).toContain(part);
    // A number that a spreadsheet would run as a formula stays text.
    expect(text).toContain("'=1+1");
    expect(text).not.toMatch(/(^|,)=1\+1/m);
  });

  it("asks for a long kind in pieces, and never gives a file with lines missing", async () => {
    const long = { ...upload, matched_count: 2500 };
    const asked: number[] = [];
    const read = (short: boolean) => async (kind: ResultKind, piece: number) => {
      if (kind !== "matched") return rows[kind] ?? [];
      asked.push(piece);
      return Array.from({ length: piece < 2 ? 1000 : short ? 499 : 500 }, () => row({}));
    };
    await csv(read(false), long);
    expect(asked).toEqual([0, 1, 2]);
    await expect(csv(read(true), long)).rejects.toThrow("rows_missing");
  });
});
