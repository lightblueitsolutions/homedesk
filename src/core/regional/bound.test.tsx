// @vitest-environment jsdom
import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { bindFormats, FALLBACK_REGIONAL } from "./bound";
import type { RegionalSettings } from "./formats";
import { RegionalProvider, useFormats } from "./RegionalProvider";

const india = bindFormats({ ...FALLBACK_REGIONAL, dateFormat: "DD/MM/YYYY" });
const germany: RegionalSettings = {
  ...FALLBACK_REGIONAL,
  timeZone: "Europe/Berlin",
  currencyCode: "EUR",
  timeFormat: "24h",
  dateFormat: "DD.MM.YYYY",
  numberFormat: "dot_comma",
};
const berlin = bindFormats(germany);
const at = "2026-11-23T20:05:00Z";

describe("bindFormats", () => {
  it("prints a moment in each company's own zone, clock and date style", () => {
    expect(india.dateTime(at)).toBe("24/11/2026, 1:35 AM");
    expect(berlin.dateTime(at)).toBe("23.11.2026, 21:05");
    expect(berlin.time(at, { seconds: true })).toBe("21:05:00");
  });
  it("never moves a calendar day, whatever the time zone", () => {
    const honolulu = bindFormats({ ...germany, timeZone: "Pacific/Honolulu" });
    expect(honolulu.day("2026-11-24")).toBe("24.11.2026");
    expect(bindFormats({ ...germany, timeZone: "Pacific/Auckland" }).day("2026-11-24")).toBe(
      "24.11.2026",
    );
  });
  it("prints a day with its weekday", () => {
    expect(berlin.weekday("2026-11-24")).toBe("Tue 24.11.2026");
    expect(berlin.weekday("soon")).toBe("soon");
  });
  it("prints amounts with the sign, or the code when there is no known sign", () => {
    expect(india.money(125000)).toBe("₹1,25,000.00");
    expect(india.money("-300")).toBe("-₹300.00");
    expect(india.money(-0.001)).toBe("₹0.00");
    expect(berlin.money(125000)).toBe("€125.000,00");
    expect(india.money(5, "AED")).toBe("AED 5.00");
    expect(india.money(1500, "INR", { trim: true })).toBe("₹1,500");
    expect(india.money(1500.5, "INR", { trim: true })).toBe("₹1,500.50");
  });
  it("prints counts and points", () => {
    expect(india.count(1234567)).toBe("12,34,567");
    expect(berlin.points(1200)).toBe("1.200");
    expect(berlin.points(12.5)).toBe("12,50");
  });
  it("prints months", () => {
    expect(india.month("2026-11")).toBe("November 2026");
    expect(india.month("2026-11", { short: true })).toBe("Nov 2026");
    expect(india.month("2026-13")).toBe("2026-13");
  });
  it("is empty for nothing, and gives odd text back as it came", () => {
    expect(india.date(null)).toBe("");
    expect(india.dateTime("not a date")).toBe("");
    expect(india.day(undefined)).toBe("");
    expect(india.day("soon")).toBe("soon");
    expect(india.money(undefined)).toBe("₹0.00");
  });
});

function Amount() {
  return <span>{useFormats().money(1000)}</span>;
}

describe("RegionalProvider", () => {
  it("gives screens the company's formats, and a branch's own inside it", () => {
    render(
      <RegionalProvider settings={{ ...FALLBACK_REGIONAL }}>
        <Amount />
        <RegionalProvider settings={germany}>
          <Amount />
        </RegionalProvider>
      </RegionalProvider>,
    );
    expect(screen.getByText("₹1,000.00")).toBeTruthy();
    expect(screen.getByText("€1.000,00")).toBeTruthy();
  });
});
