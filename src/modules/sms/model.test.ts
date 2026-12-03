import { describe, expect, it } from "vitest";
import {
  isLow,
  maskMobile,
  parseCredits,
  segmentsOf,
  smsErrorKeys,
  templateProblems,
  varCount,
} from "./model";

describe("sms model", () => {
  it("reads credits as a whole number from 1 to 1,000,000", () => {
    expect(parseCredits("500")).toBe(500);
    expect(parseCredits(" 1000000 ")).toBe(1_000_000);
    expect(parseCredits(12)).toBe(12);
    for (const bad of ["0", "1000001", "1,000", "-5", "2.5", "", "abc", null, undefined])
      expect(parseCredits(bad)).toBeNull();
  });

  it("counts SMS parts like the database (GSM 160/153, Unicode 70/67)", () => {
    expect(segmentsOf("a".repeat(160))).toBe(1);
    expect(segmentsOf("a".repeat(161))).toBe(2);
    expect(segmentsOf("a".repeat(306))).toBe(2);
    expect(segmentsOf("a".repeat(307))).toBe(3);
    expect(segmentsOf("Code 123-456 valid.")).toBe(1);
    expect(segmentsOf("മ".repeat(70))).toBe(1);
    expect(segmentsOf("മ".repeat(71))).toBe(2);
    expect(segmentsOf("മ".repeat(135))).toBe(3);
  });

  it("checks a registered text", () => {
    const ok = {
      event: "otp_points_redeem",
      dltId: "1107000000000000001",
      body: "Code {#var#} -X",
    };
    expect(templateProblems(ok)).toEqual([]);
    expect(templateProblems({ ...ok, dltId: "12" })).toEqual(["dlt_id_invalid"]);
    expect(templateProblems({ ...ok, body: "No place for a value here" })).toEqual([
      "body_invalid",
    ]);
    expect(templateProblems({ ...ok, body: "Code {#var#} and {#var#}" })).toEqual([
      "body_one_value",
    ]);
    // Link texts carry the link in one {#url#} and at most one {#var#} (DL-1553).
    expect(
      templateProblems({ ...ok, event: "rating_link", body: "Rate {#var#} at {#url#}" }),
    ).toEqual([]);
    expect(
      templateProblems({ ...ok, event: "rating_link", body: "Rate {#var#} at {#var#}" }),
    ).toEqual(["body_link_value"]);
    expect(
      templateProblems({ ...ok, event: "tracking_link", body: "Track {#url#} and {#url#}" }),
    ).toEqual(["body_link_value"]);
    expect(templateProblems({ ...ok, body: "Code {#var#} at {#url#}" })).toEqual([
      "body_one_value",
    ]);
    expect(templateProblems({ ...ok, event: "other" })).toContain("value_invalid");
    expect(varCount("{#var#} x {#var#}")).toBe(2);
  });

  it("marks the balance low at a fifth of the last top-up", () => {
    expect(isLow(20, 100)).toBe(true);
    expect(isLow(21, 100)).toBe(false);
    expect(isLow(0, 0)).toBe(false);
  });

  it("hides the middle of a mobile", () => {
    expect(maskMobile("919876543210")).toBe("91987•••••10");
    expect(maskMobile("12345")).toBe("12345");
  });

  it("turns database refusals into language keys", () => {
    expect(smsErrorKeys({ hint: "credits_invalid, note_required" })).toEqual([
      "credits_invalid",
      "note_required",
    ]);
    expect(smsErrorKeys({ hint: "something_else", code: "42501" })).toEqual(["not_allowed"]);
    expect(smsErrorKeys({ code: "22023" })).toEqual(["value_invalid"]);
    expect(smsErrorKeys(null)).toEqual(["failed"]);
  });
});
