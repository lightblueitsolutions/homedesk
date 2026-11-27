import { describe, expect, it } from "vitest";
import {
  addressPoint,
  cleanPoint,
  coordsText,
  fullNumber,
  isEmail,
  isLocateCode,
  locateErrorKey,
  locateUrl,
  pointMapsUrl,
  whatsappTo,
} from "./model";

describe("location link model", () => {
  it("accepts only long random codes", () => {
    expect(isLocateCode("a".repeat(43))).toBe(true);
    expect(isLocateCode("Ab-_9".repeat(9))).toBe(true);
    expect(isLocateCode("a".repeat(39))).toBe(false);
    expect(isLocateCode("a".repeat(65))).toBe(false);
    expect(isLocateCode("a".repeat(42) + "/")).toBe(false);
    expect(isLocateCode(null)).toBe(false);
  });

  it("builds the customer's page address", () => {
    expect(locateUrl("https://x.test/", "c".repeat(43))).toBe(`https://x.test/l/${"c".repeat(43)}`);
  });

  it("keeps only real points, rounded to 6 decimals", () => {
    expect(cleanPoint(9.98123456, 76.2823456)).toEqual({
      latitude: 9.981235,
      longitude: 76.282346,
    });
    expect(cleanPoint(0, 0)).toBeNull();
    expect(cleanPoint(91, 76)).toBeNull();
    expect(cleanPoint(9, 181)).toBeNull();
    expect(cleanPoint("9", 76)).toBeNull();
    expect(cleanPoint(Number.NaN, 76)).toBeNull();
    expect(addressPoint("9.5", "76.25")).toEqual({ latitude: 9.5, longitude: 76.25 });
    expect(addressPoint(null, null)).toBeNull();
  });

  it("shows coordinates and opens them in maps", () => {
    const p = { latitude: 9.981, longitude: 76.282 };
    expect(coordsText(p)).toBe("9.981000, 76.282000");
    expect(pointMapsUrl(p)).toBe(
      "https://www.google.com/maps/search/?api=1&query=9.981000,76.282000",
    );
  });

  it("makes the WhatsApp number from what staff typed", () => {
    expect(fullNumber("+91", "98111 00001")).toBe("919811100001");
    expect(fullNumber("+91", "09811100001")).toBe("919811100001");
    expect(fullNumber("+91", "+971 50 123 4567")).toBe("971501234567");
    expect(fullNumber("+91", "00971501234567")).toBe("971501234567");
    expect(fullNumber("+91", "123")).toBeNull();
    expect(fullNumber("+91", "")).toBeNull();
  });

  it("opens WhatsApp with the message ready, only for a plausible number", () => {
    expect(whatsappTo("919811100001", "Hi & bye")).toBe(
      "https://wa.me/919811100001?text=Hi%20%26%20bye",
    );
    expect(whatsappTo("1234", "x")).toBeNull();
    expect(whatsappTo(null, "x")).toBeNull();
  });

  it("checks email addresses plainly", () => {
    expect(isEmail("a@b.co")).toBe(true);
    expect(isEmail("a@b")).toBe(false);
    expect(isEmail("a b@c.com")).toBe(false);
  });

  it("maps unknown refusals to a general one", () => {
    expect(locateErrorKey("locate_off")).toBe("locate_off");
    expect(locateErrorKey("something_else")).toBe("failed");
    expect(locateErrorKey(undefined)).toBe("failed");
  });
});
