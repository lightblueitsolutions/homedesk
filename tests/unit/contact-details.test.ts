import { describe, expect, it } from "vitest";
// @ts-expect-error plain JavaScript CI helper without type declarations
import { contactDetails } from "../../scripts/check-contact-details.mjs";

describe("contact details in documents (DL-5201)", () => {
  it("finds a real-looking mobile number, with or without the country code", () => {
    // Built from parts so this file holds no whole number.
    const n = "98470" + "61728";
    for (const text of [`call ${n}`, `(+91${n})`, `+91 ${n.slice(0, 5)} ${n.slice(5)}`, `0${n}`])
      expect(contactDetails(text), text).toEqual(["phone number"]);
  });
  it("finds a real-looking email address", () => {
    expect(contactDetails("write to head@" + "somecompany.com today")).toEqual(["email address"]);
  });
  it("accepts invented examples and plain long numbers", () => {
    for (const text of [
      "+919999900001",
      "9847012345",
      "practice-owner@example.com",
      "a@example.invalid",
      "no-reply@homedesk.in",
      "Organisation ID 5494749536",
      "migration 20261226000000",
      "run 98470617281",
    ])
      expect(contactDetails(text), text).toEqual([]);
  });
});
