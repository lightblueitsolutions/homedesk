import { describe, expect, it } from "vitest";
import {
  NO_SMS_OPTIONS,
  codeAnswerKey,
  linkBaseFrom,
  parseCode,
  smsOptionErrorKeys,
  smsOptionsView,
} from "./model";

const all = { otp_cancel: true, otp_mobile_change: true, rating_link: true, tracking_link: true };
const on = {
  rating_link_by_sms: true,
  tracking_link_by_sms: true,
  mobile_code_needed: true,
  cancel_by_code: true,
};

describe("SMS options model", () => {
  it("reads a typed code: 6 digits, spaces ignored", () => {
    expect(parseCode("123456")).toBe("123456");
    expect(parseCode(" 123 456 ")).toBe("123456");
    expect(parseCode("12345")).toBeNull();
    expect(parseCode("12345a")).toBeNull();
    expect(parseCode(123456)).toBeNull();
  });

  it("builds links only from the configured https address, never a visitor's", () => {
    expect(linkBaseFrom("https://homedesk.example/")).toBe("https://homedesk.example");
    expect(linkBaseFrom("https://HomeDesk.Example/some/path")).toBe("https://homedesk.example");
    expect(linkBaseFrom("http://homedesk.example")).toBeNull();
    expect(linkBaseFrom("https://user:pw@homedesk.example")).toBeNull();
    expect(linkBaseFrom("")).toBeNull();
    expect(linkBaseFrom(undefined)).toBeNull();
    expect(linkBaseFrom("not a url")).toBeNull();
  });

  it("offers an option only when switched on AND it can be sent now", () => {
    expect(smsOptionsView(on, all, "https://h.example")).toEqual({
      cancelByCode: true,
      cancelCodeUnavailable: false,
      mobileCode: true,
      ratingBySms: true,
      trackingBySms: true,
    });
    // Gateway not set up (smsAvailable says no to everything): the company still asks for the
    // code, so the cancel waits for a manager.
    expect(smsOptionsView(on, {}, "https://h.example")).toEqual({
      ...NO_SMS_OPTIONS,
      cancelCodeUnavailable: true,
    });
    expect(smsOptionsView(on, all, null).ratingBySms).toBe(false);
    expect(
      smsOptionsView({ ...on, rating_link_by_sms: false }, all, "https://h.example").ratingBySms,
    ).toBe(false);
    expect(smsOptionsView(null, all, "https://h.example")).toEqual(NO_SMS_OPTIONS);
  });

  it("turns the database's refusals into language keys", () => {
    expect(smsOptionErrorKeys({ hint: "sms_no_credits", code: "23514" }).errors).toEqual([
      "sms_no_credits",
    ]);
    expect(
      smsOptionErrorKeys({ hint: "00000000-0000-4000-8000-000000000001", code: "23505" }),
    ).toEqual({
      errors: ["mobile_taken"],
      otherCustomerId: "00000000-0000-4000-8000-000000000001",
    });
    expect(smsOptionErrorKeys({ code: "42501" }).errors).toEqual(["not_allowed"]);
    expect(smsOptionErrorKeys({ code: "P0002" }).errors).toEqual(["not_found"]);
    expect(
      smsOptionErrorKeys({ code: "23514", message: "Enter a valid mobile number." }).errors,
    ).toEqual(["mobile_invalid"]);
    expect(smsOptionErrorKeys(null).errors).toEqual(["failed"]);
    expect(smsOptionErrorKeys({ hint: "something_else", code: "XX000" }).errors).toEqual([
      "failed",
    ]);
  });

  it("turns the server's code check into language keys", () => {
    expect(codeAnswerKey("wrong")).toBe("code_wrong");
    expect(codeAnswerKey("expired")).toBe("code_expired");
    expect(codeAnswerKey("too_many_tries")).toBe("code_too_many_tries");
    expect(codeAnswerKey("used")).toBe("code_used");
    expect(codeAnswerKey("not_found")).toBe("otp_not_found");
    expect(codeAnswerKey("??")).toBe("failed");
  });
});
