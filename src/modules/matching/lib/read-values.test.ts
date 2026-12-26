import { describe, expect, it } from "vitest";
import type { Cell } from "@/core/files/table";
import { amountReader, dayReader } from "./read-values";

const c = (text: string, more: Partial<Cell> = {}): Cell => ({ text, ...more });
const amounts = (texts: string[], format: Parameters<typeof amountReader>[1] = "indian") => {
  const read = amountReader(
    texts.map((x) => c(x)),
    format,
    "INR",
  );
  return texts.map((x) => read(c(x)));
};
const days = (texts: string[], format: Parameters<typeof dayReader>[1] = "DD/MM/YYYY") => {
  const read = dayReader(
    texts.map((x) => c(x)),
    format,
  );
  return texts.map((x) => read(c(x)));
};

describe("amounts", () => {
  it("reads the usual ways of writing them", () => {
    expect(
      amounts([
        "1,234.50",
        "1,23,456.78",
        "12,34,567",
        "₹ 1,180.00",
        "Rs. 250",
        "Rs250.5",
        "INR 90",
        "1180/-",
        "  75 ",
        "0",
        ".50",
        "1180.0000",
      ]),
    ).toEqual([
      "1234.50",
      "123456.78",
      "1234567.00",
      "1180.00",
      "250.00",
      "250.50",
      "90.00",
      "1180.00",
      "75.00",
      "0.00",
      "0.50",
      "1180.00",
    ]);
  });

  it("keeps amounts below zero", () => {
    expect(amounts(["-500", "(1,250.00)", "500-", "₹ -20", "-₹20", "−30"])).toEqual([
      "-500.00",
      "-1250.00",
      "-500.00",
      "-20.00",
      "-20.00",
      "-30.00",
    ]);
  });

  it("never guesses: what is not an amount stays unread", () => {
    expect(
      amounts([
        "",
        "abc",
        "12 months",
        "1,23",
        "1.2.3",
        "1,1180",
        "=1+1",
        "--5",
        "(5",
        "1.18E+3",
        "9999999999999",
        "USD 5",
        "1,180.00",
      ]),
    ).toEqual([...Array(12).fill(null), "1180.00"]);
  });

  it("leaves unclear amounts unread when one odd line speaks against the company's way", () => {
    // 1,180 is 1180 or 1.18, and the only clear line says the second: nobody can know.
    expect(amounts(["1,180", "2,360", "3,540", "500", "1,23"])).toEqual([
      null,
      null,
      null,
      "500.00",
      null,
    ]);
    expect(amounts(["1.180", "2.500", "12.750", "1.180,50"])).toEqual([null, null, null, null]);
    // Many clear lines and one odd one: the odd one stays unread, the others are sure.
    const file = [...Array(12).fill("1,250.00"), "1,180", "1,23"];
    expect(amounts(file)).toEqual([...Array(12).fill("1250.00"), "1180.00", null]);
  });

  it("knows a comma as the decimal sign: by the company, or by the file itself", () => {
    expect(amounts(["1.234,50", "1.180", "7,5"], "dot_comma")).toEqual([
      "1234.50",
      "1180.00",
      "7.50",
    ]);
    expect(amounts(["1 234,50", "1\u202f180"], "space_comma")).toEqual(["1234.50", "1180.00"]);
    expect(amounts(["1'234.50"], "apostrophe_dot")).toEqual(["1234.50"]);
    // The company writes 1,234.50, but this file plainly does not.
    expect(amounts(["1.234,50", "2.000"], "indian")).toEqual(["1234.50", "2000.00"]);
    // A file that does both: the company's way, and the other lines stay unread.
    expect(amounts(["1.234,50", "1,234.50"], "indian")).toEqual([null, "1234.50"]);
  });

  it("reads Dr and Cr only when every amount in the file has the same one", () => {
    expect(amounts(["1,180.00 Cr", "20.00 Cr.", "0"])).toEqual(["1180.00", "20.00", "0.00"]);
    expect(amounts(["1,180.00 Cr", "20.00 Dr"])).toEqual([null, null]);
    // Most likely a bill that was given back: not guessed, and never counted as a sale.
    expect(amounts(["1000.00", "1200.00", "200.00 Cr"])).toEqual(["1000.00", "1200.00", null]);
    const excel = [c("1000", { number: 1000 }), c("200", { number: 200, beside: " Cr" })];
    const read = amountReader(excel, "indian", "INR");
    expect(excel.map(read)).toEqual(["1000.00", null]);
  });

  it("takes the side of nearly all amounts, and leaves the few without one unread", () => {
    // A total line without its mark.
    expect(amounts(["1180.00 Dr", "600.00 Dr", "600.00 Dr", "2380.00"])).toEqual([
      "1180.00",
      "600.00",
      "600.00",
      null,
    ]);
    const many = [...Array(20).fill("5.00 Dr"), "7.00", "8.00 Dr"];
    expect(amounts(many)).toEqual([...Array(20).fill("5.00"), null, "8.00"]);
  });

  it("does not take 1.180 for 1.18 when nothing in the file says so", () => {
    expect(amounts(["1.180", "2.500", "500"])).toEqual([null, null, "500.00"]);
    expect(amounts(["1,180", "2,500"], "dot_comma")).toEqual([null, null]);
    expect(amounts(["1.180", "500.00"])).toEqual(["1.18", "500.00"]);
    expect(amounts(["1,180", "2,500"])).toEqual(["1180.00", "2500.00"]);
  });

  it("reads a space inside an amount only where spaces part the thousands", () => {
    expect(amounts(["100 200", "12 34"])).toEqual([null, null]);
    expect(amounts(["100 200", "12 34"], "space_comma")).toEqual(["100200.00", null]);
  });

  it("takes numbers from Excel as they are, without the dust of its sums", () => {
    const read = amountReader([], "dot_comma", "INR");
    expect(read(c("1180.0000000000002", { number: 1180.0000000000002 }))).toBe("1180.00");
    expect(read(c("0.30000000000000004", { number: 0.1 + 0.2 }))).toBe("0.30");
    expect(read(c("1.005", { number: 1.005 }))).toBe("1.01");
    expect(read(c("-12.5", { number: -12.5 }))).toBe("-12.50");
    expect(read(c("2025-12-09", { day: "2025-12-09" }))).toBeNull();
    expect(read(c("", { noAnswer: true }))).toBeNull();
    expect(read(c("1e15", { number: 1e15 }))).toBeNull();
  });
});

describe("days", () => {
  it("reads them in the company's order, with or without the time", () => {
    expect(
      days([
        "05/01/2026",
        "5-1-26",
        "05.01.2026",
        "05/01/2026 14:30",
        "2026-01-05",
        "2026-01-05T10:00:00",
        "2026/1/5",
      ]),
    ).toEqual(Array(7).fill("2026-01-05"));
    expect(days(["01/05/2026"], "MM/DD/YYYY")).toEqual(["2026-01-05"]);
    expect(days(["01/05/2026"], "YYYY-MM-DD")).toEqual(["2026-05-01"]);
  });

  it("follows the file when the file plainly uses the other order", () => {
    expect(days(["01/05/2026", "01/25/2026"])).toEqual(["2026-01-05", "2026-01-25"]);
    expect(days(["05/01/2026", "25/01/2026"], "MM/DD/YYYY")).toEqual(["2026-01-05", "2026-01-25"]);
    // One odd line does not turn the others over; what is unclear is not guessed.
    expect(days(["03/04/2026", "05/04/2026", "07/07/2026", "06/04/2026", "04/13/2026"])).toEqual([
      null,
      null,
      "2026-07-07",
      null,
      null,
    ]);
    // Both orders in one file: the company's, and the other lines stay unread.
    expect(days(["25/01/2026", "01/26/2026"])).toEqual(["2026-01-25", null]);
  });

  it("reads the time in its usual forms, and is quick about a cell that is no day", () => {
    expect(
      days([
        "25/4/2026, 10:30 AM",
        "25.04.2026 14.30",
        "2026-04-25T10:30:00.000Z",
        "25-Apr-2026 9:05 pm",
      ]),
    ).toEqual(Array(4).fill("2026-04-25"));
    const started = Date.now();
    expect(days([`1${" ".repeat(500_000)}2`])).toEqual([null]);
    expect(Date.now() - started).toBeLessThan(500);
  });

  it("leaves days unread that Excel most likely turned round", () => {
    // A day-first file opened in an Excel that is set to month first: 05/01 becomes 1 May, 25/01 stays text.
    const col = [
      c("2026-05-01", { day: "2026-05-01" }),
      c("2026-06-01", { day: "2026-06-01" }),
      c("25/01/2026"),
    ];
    const read = dayReader(col, "DD/MM/YYYY");
    expect(col.map(read)).toEqual([null, null, "2026-01-25"]);
    expect(read.turned).toBe(true);
    const fine = [
      c("2026-05-21", { day: "2026-05-21" }),
      c("2026-06-01", { day: "2026-06-01" }),
      c("25/01/2026"),
    ];
    expect(fine.map(dayReader(fine, "DD/MM/YYYY"))).toEqual([
      "2026-05-21",
      "2026-06-01",
      "2026-01-25",
    ]);
  });

  it("reads month names", () => {
    expect(
      days(["5-Jan-26", "05 January 2026", "Jan 5, 2026", "5 Sept 2026", "Mon, 5 Jan 2026"]),
    ).toEqual(["2026-01-05", "2026-01-05", "2026-01-05", "2026-09-05", "2026-01-05"]);
  });

  it("reads days from Excel, and nothing that is not a day", () => {
    const read = dayReader([], "DD/MM/YYYY");
    expect(read(c("2026-01-05", { day: "2026-01-05" }))).toBe("2026-01-05");
    expect(read(c("46000", { number: 46000 }))).toBeNull();
    expect(read(c("9999-12-31", { day: "9999-12-31" }))).toBeNull();
    expect(days(["", "31/02/2026", "soon", "1/2", "00/01/2026", "05/01/0026"])).toEqual(
      Array(6).fill(null),
    );
    expect(days(["20260105"])).toEqual(["2026-01-05"]);
  });
});
