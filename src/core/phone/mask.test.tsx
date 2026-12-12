import { render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { DialNumber } from "@/modules/leads/components/DialNumber";
import { PhoneMaskProvider } from "./PhoneMaskProvider";
import { displayPhone, maskForScreen, setBrowserPhoneMask } from "./mask";

// Standard 6.1 section 12.6 (DL-3470): a company may hide phone numbers on screen; tap-to-call
// still dials the full number.

describe("phone masking", () => {
  afterEach(() => setBrowserPhoneMask(false));

  it("keeps only the last four digits", () => {
    expect(maskForScreen("+919847012345")).toBe("•••• 2345");
    expect(maskForScreen("")).toBe("");
    expect(maskForScreen(null)).toBe("");
  });

  it("shows numbers in full while the company has masking off", () => {
    setBrowserPhoneMask(false);
    expect(displayPhone("+919847012345")).toBe("+91 98470 12345");
  });

  it("hides the number on screen but the call link dials it in full", () => {
    render(
      <PhoneMaskProvider masked>
        <DialNumber mobile="+919847012345" countryCode="+91" />
      </PhoneMaskProvider>,
    );
    const link = screen.getByRole("link");
    expect(link.textContent).toContain("•••• 2345");
    expect(link.textContent).not.toContain("98470");
    expect(link.getAttribute("href")).toBe("tel:+919847012345");
  });
});
