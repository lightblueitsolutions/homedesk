import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import examples from "libphonenumber-js/examples.mobile.json";
import {
  getCountries,
  getCountryCallingCode,
  getExampleNumber,
  parsePhoneNumberFromString,
} from "libphonenumber-js";
import { codeOf } from "./grouping";
import { CODES, text } from "./make-grouping";
import { formatPhone, splitPhone } from "./phone";

const chosen = new Set(CODES.split(" "));
const samples = getCountries().map((iso) => ({
  iso,
  code: String(getCountryCallingCode(iso)),
  number: getExampleNumber(iso, examples)!.number as string,
}));

describe("numbers without the number plans of all countries (DL-6240)", () => {
  it("knows the calling code of every country", () => {
    const wrong = samples.filter((s) => codeOf(s.number.slice(1)) !== s.code);
    expect(wrong).toEqual([]);
  });

  it("is written like the library for every country a company can choose", () => {
    const seen = new Set<string>();
    const wrong: string[] = [];
    const landlines = ["+914842312345", "+911123456789", "+97142345678", "+442079460958"];
    const more = ["+12015550123", "+4930123456", "+33123456789", "+31201234567"];
    const rest = samples.filter((s) => chosen.has(s.code)).map((s) => s.number);
    for (const n of [...rest, ...landlines, ...more]) {
      const parsed = parsePhoneNumberFromString(n)!;
      seen.add(parsed.countryCallingCode);
      if (formatPhone(n) !== parsed.formatInternational())
        wrong.push(`${formatPhone(n)} should be ${parsed.formatInternational()}`);
    }
    expect(wrong).toEqual([]);
    expect(seen.size).toBe(chosen.size);
  });

  it("splits a number into its code and the rest like the library", () => {
    const wrong = samples.filter(({ number }) => {
      const parsed = parsePhoneNumberFromString(number)!;
      const ours = splitPhone(number, "+91");
      return (
        ours.code !== `+${parsed.countryCallingCode}` || ours.national !== parsed.nationalNumber
      );
    });
    expect(wrong).toEqual([]);
  });

  it("writes a number of another country in threes", () => {
    expect(formatPhone("+351912345678")).toBe("+351 912 345 678");
    expect(formatPhone("+5511961234567")).toBe("+55 119 612 34567");
  });

  it("is up to date with the library (node src/core/phone/make-grouping.ts)", () => {
    expect(readFileSync("src/core/phone/grouping.generated.ts", "utf8")).toBe(text());
  });
});
