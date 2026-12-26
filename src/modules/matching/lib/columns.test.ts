import { describe, expect, it } from "vitest";
import type { Line } from "@/core/files/table";
import { columnLabels, findHeader, guessColumns } from "./columns";

const sheet = (...rows: string[][]): Line[] =>
  rows.map((r, i) => ({
    line: i + 1,
    cells: r.map((text) =>
      /^\d+(\.\d+)?$/.test(text) ? { text, number: Number(text) } : { text },
    ),
  }));

describe("finding the line with the column names", () => {
  it("skips the title lines above it", () => {
    const rows = sheet(
      ["Sales register"],
      ["From 01/04/2026 to 30/04/2026"],
      ["Date", "Party", "Bill No.", "Net Amount"],
      ["01/04/2026", "A", "S1", "100"],
    );
    expect(findHeader(rows, null)).toBe(2);
  });

  it("finds the names used last time, whatever they are", () => {
    const rows = sheet(["Doc", "X", "Y"], ["Kuitti", "Summa", "Pvm"], ["1", "2", "3"]);
    expect(findHeader(rows, { number: "Kuitti", amount: "Summa" })).toBe(1);
  });

  it("knows the names also beside tax rates written as numbers", () => {
    const rows = sheet(["Bill No", "5", "18", "Amount"], ["S1", "2", "3", "100"]);
    expect(findHeader(rows, null)).toBe(0);
  });

  it("knows a file without column names", () => {
    expect(findHeader(sheet(["S1", "100", "01/04/2026"], ["S2", "200", "02/04/2026"]), null)).toBe(
      -1,
    );
    // A bill with an amount and a day in words is still a bill.
    expect(findHeader(sheet(["INV-1", "Rs 500", "5 Apr 2026"]), null)).toBe(-1);
    expect(columnLabels(sheet(["S1", "100"]), -1)).toEqual([
      { value: "Column A", name: null, letter: "A" },
      { value: "Column B", name: null, letter: "B" },
    ]);
  });

  it("tells two columns with the same name, or none, apart", () => {
    const labels = columnLabels(sheet(["Amount", "Amount", ""], ["1", "2", "3"]), 0);
    expect(labels.map((l) => l.value)).toEqual(["Amount", "Amount (B)", "Column C"]);
  });
});

describe("choosing the columns", () => {
  const labels = (...names: string[]) =>
    columnLabels(
      sheet(
        names,
        names.map(() => "1"),
      ),
      0,
    );

  it("by the names used last time, in any letter case", () => {
    expect(
      guessColumns(labels("Bill no", "net", "Gross", "When"), {
        number: "Bill No",
        amount: "Gross",
        date: "When",
      }),
    ).toEqual({ number: 0, amount: 2, date: 3 });
  });

  it("by the usual names, the net amount before the gross one", () => {
    expect(
      guessColumns(labels("Vch No.", "Invoice Date", "Taxable Value", "Total", "Net Amount"), null),
    ).toEqual({
      number: 0,
      amount: 4,
      date: 1,
    });
    expect(guessColumns(labels("Invoice_Number", "Grand Total"), null)).toEqual({
      number: 0,
      amount: 1,
      date: -1,
    });
  });

  it("leaves open what it does not know", () => {
    expect(guessColumns(labels("Alpha", "Beta"), null)).toEqual({
      number: -1,
      amount: -1,
      date: -1,
    });
    // Last time had a date column; this file does not.
    expect(
      guessColumns(labels("Bill No", "Net"), { number: "Bill No", amount: "Net", date: "Day" })
        .date,
    ).toBe(-1);
    // Last time there was none on purpose: it is not switched on again by itself.
    expect(
      guessColumns(labels("Bill No", "Net", "Date"), { number: "Bill No", amount: "Net" }).date,
    ).toBe(-1);
  });
});
