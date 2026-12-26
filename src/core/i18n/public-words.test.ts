import { describe, expect, it } from "vitest";
import { en } from "@/locales/en/index.generated";

// Everything in the shared list is sent to every visitor's browser, so the Product Admin Console's
// words (standard 8.1 section 24.1) are not in it.
describe("the shared language list", () => {
  it("holds no word of the admin console", () => {
    expect(Object.keys(en)).not.toContain("console");
    expect(JSON.stringify(en)).not.toContain("Product ID");
  });
});
