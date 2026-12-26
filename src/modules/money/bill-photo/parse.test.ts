import { describe, expect, it } from "vitest";
import { amountInWords, decideTotal, numberSeen, parseBill, toPaise, type Word } from "./parse";

/** Words laid out as a printed bill: one array per line, the last word at the right edge. */
function bill(...lines: string[]): Word[] {
  return lines.flatMap((line, i) => {
    const parts = line.split(" ");
    return parts.map((text, k) => {
      const last = k === parts.length - 1 && parts.length > 1;
      const x0 = last ? 800 : 20 + k * 120;
      return { text, x0, x1: x0 + 100, y0: i * 40, y1: i * 40 + 24 };
    });
  });
}
const total = (words: Word[], again: number | null = null) =>
  decideTotal(parseBill(words), again).total;

describe("an amount on a bill", () => {
  it.each([
    ["1,250.00", 125000],
    ["1,25,000.50", 12500050],
    ["Rs.900.00", 90000],
    ["967,00", 96700],
    ["900", null],
    ["12.345", null],
    ["abc", null],
  ])("%s is read as %s paise", (text, paise) => expect(toPaise(text)).toBe(paise));

  it("is understood in words", () => {
    expect(amountInWords("Rupees One Thousand Two Hundred and Fifty Only")).toBe(125000);
    expect(amountInWords("Two lakh five thousand only")).toBe(20500000);
    expect(amountInWords("Rupees Fifty and forty paise only")).toBeNull();
    expect(amountInWords("Thank you, visit again")).toBeNull();
  });
});

describe("the total of a bill", () => {
  const plain = bill(
    "Bill No: A-1042",
    "Item 500.00",
    "Sub Total 1000.00",
    "Tax 50.00",
    "Grand Total 1050.00",
  );

  it("counts when the bill's own lines add up to it", () => expect(total(plain)).toBe(105000));
  it("counts when the words on the bill say the same", () =>
    expect(total(bill("Total 780.00", "Rupees Seven Hundred Eighty Only"))).toBe(78000));
  it("counts when the cash given less the change is the same", () =>
    expect(total(bill("Net Amount 780.00", "Cash 1000.00", "Change 220.00"))).toBe(78000));

  it("is not sure when the lines add up to something else", () =>
    expect(
      total(bill("Sub Total 1000.00", "Tax 50.00", "Grand Total 1950.00"), 195000),
    ).toBeNull());
  it("is not sure when two totals differ", () =>
    expect(total(bill("Total Amount 500.00", "Net Amount 700.00"), 70000)).toBeNull());
  it("is not sure about a lone figure that two looks read differently", () =>
    expect(total(bill("Total Rs.500.00"), 50600)).toBeNull());
  it("is not sure about a lone figure whose first digit may be a rupee sign", () =>
    expect(total(bill("Total 2500.00"), 250000)).toBeNull());
  it("takes a lone figure with a clear currency sign that two looks agree on", () =>
    expect(total(bill("Total Rs.500.00"), 50000)).toBe(50000));
  it("asks for a second look before it believes odd paise", () => {
    const odd = bill("Sub Total 2331.60", "Grand Total 2331.60");
    expect(total(odd)).toBeNull();
    expect(total(odd, 233160)).toBe(233160);
  });
  it("sees a rupee sign that was read as a digit", () =>
    expect(total(bill("Sub Total 1000.00", "Tax 50.00", "Grand Total 21050.00"))).toBe(105000));
  it("is nothing on a page without a total", () =>
    expect(total(bill("Hello there", "Table 4"))).toBeNull());
});

describe("the typed bill number", () => {
  const rows = parseBill(bill("Bill No: A-1042", "Amount 856.00")).rows;
  it("is seen only when it is exactly there", () => {
    expect(numberSeen(rows, "a1042")).toBe(true);
    expect(numberSeen(rows, "A-1043")).toBe(false);
    expect(numberSeen(rows, "A-104")).toBe(false);
  });
  it("is never matched with an amount", () => expect(numberSeen(rows, "85600")).toBe(false));
});
