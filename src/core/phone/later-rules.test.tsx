import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";

// The library as a browser gets it: not there until it was asked for (package.json, "imports").
let give: (ok: boolean) => void;
let there = false;
vi.mock("#phone-library", async () => {
  const { full } = await vi.importActual<typeof import("./library-full")>("./library-full");
  return {
    phoneLibrary: () => (there ? full : null),
    loadPhoneLibrary: () =>
      there
        ? Promise.resolve(true)
        : new Promise<boolean>((done) => {
            give = (ok) => {
              there = ok;
              done(ok);
            };
          }),
  };
});

describe("a phone box before the number plans have arrived (DL-6240)", () => {
  beforeEach(() => {
    there = false;
    vi.resetModules();
  });

  it("checks a number by its shape, and by the plan once it is there", async () => {
    const { isValidPhone, loadPhoneRules, toE164 } = await import("./phone");
    expect(isValidPhone("+919847012345")).toBe(true);
    expect(isValidPhone("+91984701234")).toBe(false);
    expect(isValidPhone("+971501234567")).toBe(true);
    expect(isValidPhone("+9715012345")).toBe(false);
    expect(isValidPhone("+4412")).toBe(false);
    expect(toE164("971501234567", "+971")).toBe("+971501234567");
    expect(toE164("501234567", "+971")).toBe("+971501234567");
    // The right length, and yet no number of that country.
    expect(isValidPhone("+12001234567")).toBe(true);
    const ready = loadPhoneRules();
    give(true);
    expect(await ready).toBe(true);
    expect(isValidPhone("+12001234567")).toBe(false);
  });

  it("fetches them at the first touch and says when the countries cannot come", async () => {
    const { PhoneInput } = await import("./PhoneInput");
    render(
      <PhoneInput aria-label="Mobile" value="" defaultCode="+91" onChange={() => undefined} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Change country" }));
    expect(screen.getByText("Loading…")).toBeTruthy();
    await act(async () => give(false));
    expect(screen.getByText(/No answer came back/)).toBeTruthy();
    fireEvent.focus(screen.getByLabelText("Mobile"));
    await act(async () => give(true));
    expect(screen.getByRole("button", { name: /^India\s*\+91$/ })).toBeTruthy();
  });
});
