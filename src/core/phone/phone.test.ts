import { describe, expect, it } from "vitest";
import {
  formatPhone,
  isE164,
  isValidPhone,
  maskPhone,
  splitPhone,
  telHref,
  toE164,
  whatsAppDigits,
} from "./phone";
import { normalisePhoneInput, optionalPhoneSchema, phoneSchema } from "./schema";

describe("the shared phone helper (standard 12.4)", () => {
  it("turns any typed form into a +country number", () => {
    expect(toE164("98470 12345", "+91")).toBe("+919847012345");
    expect(toE164("971501234567", "+971")).toBe("+971501234567");
    expect(toE164("501234567", "+971")).toBe("+971501234567");
    expect(toE164("447911123456", "+44")).toBe("+447911123456");
    expect(toE164("098470-12345", "+91")).toBe("+919847012345");
    expect(toE164("0091 9847012345", "+91")).toBe("+919847012345");
    expect(toE164("919847012345", "+91")).toBe("+919847012345");
    expect(toE164("+44 7911 123456", "+91")).toBe("+447911123456");
    expect(toE164("050 123 4567", "+971")).toBe("+971501234567");
    expect(toE164("06 1234 5678", "+39")).toBe("+390612345678");
    expect(toE164("", "+91")).toBeNull();
    expect(toE164("98470 12345", "")).toBeNull();
  });

  it("uses the same rule as the database CHECK", () => {
    expect(isE164("+919847012345")).toBe(true);
    expect(isE164("9847012345")).toBe(false);
    expect(isE164("+0919847012345")).toBe(false);
    expect(isE164("+12")).toBe(false);
  });

  it("checks a complete number, with India's mobile rule", () => {
    expect(isValidPhone("+919847012345")).toBe(true);
    expect(isValidPhone("+911847012345")).toBe(false);
    expect(isValidPhone("+91984701234")).toBe(false);
    expect(isValidPhone("+447911123456")).toBe(true);
    expect(isValidPhone("+971501234567")).toBe(true);
    // A branch landline is allowed where any number is.
    expect(isValidPhone("+914842312345", "any")).toBe(true);
    expect(isValidPhone("+914842312345", "mobile")).toBe(false);
  });

  it("splits a saved number into its own code and the national part", () => {
    expect(splitPhone("+447911123456", "+91")).toEqual({ code: "+44", national: "7911123456" });
    expect(splitPhone("+919847012345", "+91")).toEqual({ code: "+91", national: "9847012345" });
    expect(splitPhone("", "+971")).toEqual({ code: "+971", national: "" });
    expect(splitPhone("9847012345", "+91")).toEqual({ code: "+91", national: "9847012345" });
  });

  it("formats, masks and links", () => {
    expect(formatPhone("+919847012345")).toBe("+91 98470 12345");
    expect(maskPhone("+919847012345")).toBe("******2345");
    expect(telHref("+919847012345")).toBe("tel:+919847012345");
    expect(telHref("9847012345", "+91")).toBe("tel:+919847012345");
    expect(whatsAppDigits("+919847012345")).toBe("919847012345");
    expect(whatsAppDigits("9847012345", "+91")).toBe("919847012345");
    expect(whatsAppDigits(null)).toBeNull();
  });

  it("has one shared schema for server actions", () => {
    expect(phoneSchema("+91").parse("98470 12345")).toBe("+919847012345");
    expect(phoneSchema("+91").safeParse("12345").success).toBe(false);
    expect(optionalPhoneSchema("+91").parse("")).toBeNull();
    expect(optionalPhoneSchema("+91").safeParse("12").success).toBe(false);
    expect(normalisePhoneInput("+44 7911 123456", "+91")).toBe("+447911123456");
    expect(normalisePhoneInput("1", "+91")).toBeNull();
  });
});
