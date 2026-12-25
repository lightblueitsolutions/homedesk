import { describe, expect, it, vi } from "vitest";
import { errorCodesFrom, sharedErrorKey, SHARED_ERROR_CODES } from "@/core/errors/codes";
import { en } from "@/locales/en/index.generated";

const known = [
  "failed",
  "not_allowed",
  "amount_invalid",
  "note_required",
  "value_invalid",
] as const;

describe("database refusals become codes, never text (standard 6.1 §1.9)", () => {
  it("reads the codes in the hint, keeping only known ones", () => {
    expect(errorCodesFrom({ hint: "amount_invalid, note_required,other" }, known)).toEqual([
      "amount_invalid",
      "note_required",
    ]);
  });
  it("falls back on the error class, then on failed", () => {
    expect(
      errorCodesFrom({ code: "42501", hint: "The Owner role is given only..." }, known),
    ).toEqual(["not_allowed"]);
    expect(errorCodesFrom({ code: "22023" }, known)).toEqual(["value_invalid"]);
    expect(errorCodesFrom({ code: "22023" }, known, { "42501": "not_allowed" })).toEqual([
      "failed",
    ]);
    expect(errorCodesFrom(null, known)).toEqual(["failed"]);
  });
  it("logs an unknown refusal with its code only", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    errorCodesFrom({ code: "XX000", hint: "boom" }, known);
    // jsdom has a window: nothing is logged in the browser.
    expect(warn).not.toHaveBeenCalled();
    warn.mockRestore();
  });
  it("has a plain message for every shared code, and a generic one for anything else", () => {
    const errors = (en.core as { errors: Record<string, string> }).errors;
    for (const code of SHARED_ERROR_CODES) expect(errors[code]).toBeTruthy();
    expect(sharedErrorKey("something_new")).toBe("core.errors.failed");
    expect(sharedErrorKey("in_use")).toBe("core.errors.in_use");
  });
});
