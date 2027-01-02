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

it("names the time zone beside a moment that is read in several places", () => {
  expect(india.zoned("2026-12-24T06:00:00Z")).toBe("24/12/2026, 11:30 AM (Asia/Kolkata)");
  expect(berlin.zoned("2026-12-24T06:00:00Z")).toMatch(/\(Europe\/Berlin\)$/);
  expect(india.zoned(null)).toBe("");
});
const at = "2026-11-23T20:05:00Z";

describe("bindFormats", () => {
  it("prints a moment in each company's own zone, clock and date style", () => {
    expect(india.dateTime(at)).toBe("24/11/2026, 1:35 AM");
    expect(berlin.dateTime(at)).toBe("23.11.2026, 21:05");
    expect(berlin.time(at, { seconds: true })).toBe("21:05:00");
  });
  it("writes the same short month as the database: Sep, never Sept", () => {
    const words = bindFormats(FALLBACK_REGIONAL);
    expect(words.day("2026-09-10")).toBe("10 Sep 2026");
    expect(words.day("2026-05-03")).toBe("3 May 2026");
  });
  it("shows seconds where the order of events matters", () => {
    expect(india.dateTime("2026-11-23T20:05:09Z", { seconds: true })).toBe(
      "24/11/2026, 1:35:09 AM",
    );
  });
  it("never moves a calendar day, whatever the time zone", () => {
    const honolulu = bindFormats({ ...germany, timeZone: "Pacific/Honolulu" });
    expect(honolulu.day("2026-11-24")).toBe("24.11.2026");
    expect(honolulu.date("2026-11-24")).toBe("24.11.2026");
    expect(bindFormats({ ...germany, timeZone: "Pacific/Auckland" }).day("2026-11-24")).toBe(
      "24.11.2026",
    );
  });
  it("prints a day with its weekday", () => {
    expect(berlin.weekday("2026-11-24")).toBe("Tue 24.11.2026");
    expect(berlin.weekday("soon")).toBe("soon");
    expect(india.weekdayName("2026-11-24")).toBe("Tuesday");
  });
  it("prints a time of day on the company's clock", () => {
    expect(india.clock("03:00:00")).toBe("3:00 AM");
    expect(india.clock("00:05")).toBe("12:05 AM");
    expect(berlin.clock("15:30")).toBe("15:30");
    expect(india.clock("soon")).toBe("soon");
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
  it("prints a length of time in its two largest parts", () => {
    expect(india.duration(0)).toBe("0 min");
    expect(india.duration(45.9)).toBe("45 min");
    expect(india.duration(60)).toBe("1 h");
    expect(india.duration(185)).toBe("3 h 5 min");
    expect(india.duration(24 * 60)).toBe("1 d");
    expect(india.duration(24 * 60 + 15, { hoursOnly: true })).toBe("24 h 15 min");
    expect(india.duration(335 * 60 + 21)).toBe("13 d 23 h");
    expect(india.duration(1200 * 24 * 60)).toBe("1,200 d");
    expect(india.duration(-20)).toBe("0 min");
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
