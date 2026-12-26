import { describe, expect, it } from "vitest";
import type { Line } from "@/core/files/table";
import { linesToSend, MAX_LINES, MAX_SEND_BYTES } from "./lines";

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
});
