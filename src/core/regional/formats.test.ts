import { describe, expect, it } from "vitest";
import {
  DATE_FORMATS,
  countryName,
  formatDate,
  formatDateTime,
  formatMoney,
  formatNumber,
  formatTime,
  isDateFormat,
  isNumberFormat,
  isTimeFormat,
  resolveRegional,
  type RegionalSettings,
} from "./formats";

const india: RegionalSettings = {
  countryCode: "IN",
  stateCode: "IN-KL",
  phoneCountryCode: "+91",
  timeZone: "Asia/Kolkata",
  currencyCode: "INR",
  timeFormat: "12h",
  dateFormat: "DD/MM/YYYY",
  numberFormat: "indian",
};
// 31 Dec 2026, 22:35 UTC = 1 Jan 2027, 04:05 in India: the company's time zone decides the day.
const lateUtc = new Date(Date.UTC(2026, 11, 31, 22, 35, 9));

describe("formatDate", () => {
  it("uses the company's time zone, never the browser's", () => {
    expect(formatDate(lateUtc, india)).toBe("01/01/2027");
    expect(formatDate(lateUtc, { ...india, timeZone: "Europe/London" })).toBe("31/12/2026");
  });
  it("writes every format on the list", () => {
    const got = DATE_FORMATS.map((f) => formatDate(lateUtc, { timeZone: "UTC", dateFormat: f }));
    expect(got).toEqual([
      "31/12/2026",
      "12/31/2026",
      "2026-12-31",
      "31-12-2026",
      "31.12.2026",
      "31 Dec 2026",
    ]);
  });
});

describe("formatTime", () => {
  it("12-hour with AM/PM, 24-hour without", () => {
    expect(formatTime(lateUtc, india)).toBe("4:05 AM");
    expect(formatTime(lateUtc, { timeZone: "UTC", timeFormat: "24h" })).toBe("22:35");
    expect(formatTime(lateUtc, { timeZone: "UTC", timeFormat: "12h" })).toBe("10:35 PM");
  });
  it("adds seconds when asked", () => {
    expect(formatTime(lateUtc, { timeZone: "UTC", timeFormat: "24h" }, { seconds: true })).toBe(
      "22:35:09",
    );
  });
  it("midnight and noon read naturally", () => {
    const midnight = new Date(Date.UTC(2026, 0, 1, 0, 0));
    const noon = new Date(Date.UTC(2026, 0, 1, 12, 0));
    expect(formatTime(midnight, { timeZone: "UTC", timeFormat: "12h" })).toBe("12:00 AM");
    expect(formatTime(noon, { timeZone: "UTC", timeFormat: "12h" })).toBe("12:00 PM");
    expect(formatTime(midnight, { timeZone: "UTC", timeFormat: "24h" })).toBe("00:00");
  });
  it("date and time together", () => {
    expect(formatDateTime(lateUtc, india)).toBe("01/01/2027, 4:05 AM");
  });
});

describe("formatNumber", () => {
  it("groups in lakhs and crores for the Indian format", () => {
    expect(formatNumber(100000, india)).toBe("1,00,000.00");
    expect(formatNumber(12345678.9, india)).toBe("1,23,45,678.90");
    expect(formatNumber(999, india)).toBe("999.00");
  });
  it("groups in thousands for the others", () => {
    expect(formatNumber(1234567.891, { numberFormat: "comma_dot" })).toBe("1,234,567.89");
    expect(formatNumber(1234567.891, { numberFormat: "dot_comma" })).toBe("1.234.567,89");
    expect(formatNumber(1234567.891, { numberFormat: "space_comma" })).toBe("1 234 567,89");
    expect(formatNumber(1234567.891, { numberFormat: "apostrophe_dot" })).toBe("1'234'567.89");
  });
  it("negative numbers, whole numbers and bad input", () => {
    expect(formatNumber(-100000, india)).toBe("-1,00,000.00");
    expect(formatNumber(1500, india, 0)).toBe("1,500");
    expect(formatNumber(Number.NaN, india)).toBe("");
  });
  it("money has its currency code in front", () => {
    expect(formatMoney(250000, india)).toBe("INR 2,50,000.00");
  });
});

describe("guards and names", () => {
  it("accept only the listed formats", () => {
    expect(isTimeFormat("12h")).toBe(true);
    expect(isTimeFormat("am")).toBe(false);
    expect(isDateFormat("D MMM YYYY")).toBe(true);
    expect(isDateFormat("DD/MM/YY")).toBe(false);
    expect(isNumberFormat("indian")).toBe(true);
    expect(isNumberFormat("roman")).toBe(false);
  });
  it("country names come from the built-in list", () => {
    expect(countryName("IN")).toBe("India");
    expect(countryName("AE")).toBe("United Arab Emirates");
  });
});

describe("branch override, else company (standard 3.5)", () => {
  const company = {
    country_code: "IN",
    state_code: "IN-KL",
    phone_country_code: "+91",
    time_zone: "Asia/Kolkata",
    currency_code: "INR",
    time_format: "12h",
    date_format: "DD/MM/YYYY",
    number_format: "indian",
  };
  const none = {
    country_code: null,
    state_code: null,
    phone_country_code: null,
    time_zone: null,
    time_format: null,
    date_format: null,
    number_format: null,
  };

  it("gives the company's values with no branch or no override", () => {
    expect(resolveRegional(company, null)).toEqual(resolveRegional(company, none));
    expect(resolveRegional(company, null).timeZone).toBe("Asia/Kolkata");
  });

  it("takes each field the branch sets and inherits the rest", () => {
    const rs = resolveRegional(company, {
      ...none,
      time_zone: "Asia/Dubai",
      date_format: "DD.MM.YYYY",
    });
    expect(rs.timeZone).toBe("Asia/Dubai");
    expect(rs.dateFormat).toBe("DD.MM.YYYY");
    expect(rs.numberFormat).toBe("indian");
    expect(rs.phoneCountryCode).toBe("+91");
    expect(rs.currencyCode).toBe("INR");
  });

  it("does not carry the company's state into a branch in another country", () => {
    expect(resolveRegional(company, { ...none, country_code: "AE" }).stateCode).toBeNull();
    expect(
      resolveRegional(company, { ...none, country_code: "AE", state_code: "AE-DU" }).stateCode,
    ).toBe("AE-DU");
    expect(resolveRegional(company, { ...none, state_code: "IN-TN" }).stateCode).toBe("IN-TN");
  });
});
