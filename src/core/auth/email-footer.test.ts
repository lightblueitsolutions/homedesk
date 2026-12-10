import { describe, expect, it, vi } from "vitest";
vi.mock("server-only", () => ({}));
import { withSupportFooter } from "./email";

describe("support footer (standard 2.3)", () => {
  it("adds the company's support contact at the foot", () => {
    expect(
      withSupportFooter("Your code is 123456.", {
        name: "Demo Help Desk",
        email: "help@demo.test",
        phone: "+919800000001",
      }),
    ).toBe(
      "Your code is 123456.\n\n--\nNeed help? Contact Demo Help Desk: help@demo.test, +919800000001",
    );
  });
  it("leaves the text alone when the company has none", () => {
    expect(withSupportFooter("Hello", null)).toBe("Hello");
    expect(withSupportFooter("Hello")).toBe("Hello");
  });
});
