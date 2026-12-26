import { describe, expect, it } from "vitest";
import type { Line } from "@/core/files/table";
import { linesToSend, MAX_LINES, MAX_SEND_BYTES, packLines, unpackLines } from "./lines";

const rows: Line[] = [
  { line: 3, cells: [{ text: "Bill No" }, { text: "Net" }, { text: "Date" }] },
  { line: 4, cells: [{ text: " INV-1 " }, { text: "1,180.00" }, { text: "05/01/2026" }] },
  { line: 6, cells: [{ text: "INV-2" }, { text: "abc" }, { text: "" }] },
  { line: 7, cells: [{ text: "" }, { text: "" }, { text: "" }, { text: "a note" }] },
  { line: 8, cells: [{ text: "" }, { text: "Total" }, { text: "" }] },
  { line: 9, cells: [{ text: "INV\u00003" }, { text: "5" }] },
];
const format = { numberFormat: "indian", dateFormat: "DD/MM/YYYY", currencyCode: "INR" } as const;

describe("the lines that are sent", () => {
  it("hold the number as typed, a clean amount and day, and the file's line number", () => {
    const out = linesToSend(rows, 0, { number: 0, amount: 1, date: 2 }, format);
    expect(out.lines).toEqual([
      [4, "INV-1", "1180.00", "2026-01-05"],
      [6, "INV-2", "", ""],
      [8, "", "", ""],
      [9, "INV\u00013", "5.00", ""],
    ]);
    // Line 7 has none of the chosen columns filled: it is not a bill line, and it is counted.
    expect(out.empty).toBe(1);
    expect(out.unread).toEqual({ amount: 2, date: 3 });
  });

  it("of a CSV with more cells than column names are left unread: their cells have moved", () => {
    const moved: Line[] = [
      { line: 1, cells: [{ text: "Bill No" }, { text: "Date" }, { text: "Amount" }] },
      { line: 2, cells: ["101", "05/04/2026", "1", "180.00"].map((text) => ({ text })) },
      { line: 3, cells: ["102", "06/04/2026", "90.00", ""].map((text) => ({ text })) },
    ];
    const columns = { number: 0, date: 1, amount: 2 };
    expect(linesToSend(moved, 0, columns, format, true).lines).toEqual([
      [2, "101", "", ""],
      [3, "102", "90.00", "2026-04-06"],
    ]);
    // In Excel every cell has its own place.
    expect(linesToSend(moved, 0, columns, format).lines[0]).toEqual([
      2,
      "101",
      "1.00",
      "2026-04-05",
    ]);
  });

  it("have no day when no date column is chosen", () => {
    const out = linesToSend(rows, 0, { number: 0, amount: 1, date: -1 }, format);
    expect(out.lines[0]).toEqual([4, "INV-1", "1180.00", null]);
    expect(out.unread.date).toBe(0);
  });

  it("say when there are too many for one comparison", () => {
    const many = Array.from({ length: MAX_LINES + 1 }, (_, i) => ({
      line: i + 1,
      cells: [{ text: "A" }, { text: "1" }],
    }));
    expect(linesToSend(many, -1, { number: 0, amount: 1, date: -1 }, format).tooMany).toBe("lines");
    expect(
      linesToSend(many.slice(1), -1, { number: 0, amount: 1, date: -1 }, format).tooMany,
    ).toBeNull();
    const long = many
      .slice(1)
      .map((r) => ({ ...r, cells: [{ text: "അ".repeat(60) }, { text: "1" }] }));
    expect(linesToSend(long, -1, { number: 0, amount: 1, date: -1 }, format).tooMany).toBe("size");
    expect(MAX_SEND_BYTES).toBeLessThan(1024 * 1024);
  });

  it("are packed so that a full file of usual bills fits in one request", () => {
    const full = Array.from({ length: MAX_LINES }, (_, i) => ({
      line: i + 2,
      cells: [
        { text: `INV/2026/${String(i).padStart(6, "0")}` },
        { text: `${10000 + i}.50` },
        { text: `2026-0${1 + (i % 9)}-15` },
      ],
    }));
    const out = linesToSend(full, -1, { number: 0, amount: 1, date: 2 }, format);
    expect(out.tooMany).toBeNull();
    expect(unpackLines(packLines(out.lines))).toEqual(out.lines);
  });

  it("come out of the packing as they went in", () => {
    const lines = linesToSend(rows, 0, { number: 0, amount: 1, date: 2 }, format).lines;
    expect(unpackLines(packLines(lines))).toEqual(lines);
    const noDays = linesToSend(rows, 0, { number: 0, amount: 1, date: -1 }, format).lines;
    expect(unpackLines(packLines(noDays))).toEqual(noDays);
    // What did not come from the page is refused, not read.
    for (const bad of [
      null,
      {},
      { first: "x", lines: [] },
      { first: "2026-01-01", lines: [1] },
      { first: "2026-01-01", lines: [[1, "a", "1", 1e9]] },
    ])
      expect(unpackLines(bad)).toBeNull();
  });
});
