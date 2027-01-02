import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const AREA = "src/app/(staff)/customers";

// The area's door also lets in people who may not see customers, so no page may rely on it.
describe("every page of the customers area asks for its own right", () => {
  const pages = readdirSync(AREA, { recursive: true, encoding: "utf8" }).filter((f) =>
    /(^|\/)page\.tsx$/.test(f),
  );

  it("finds the pages", () => expect(pages.length).toBeGreaterThanOrEqual(5));

  it.each(pages)("%s", (file) => {
    const text = readFileSync(join(AREA, file), "utf8");
    expect(text).toMatch(
      file.startsWith("flags/")
        ? /await requireScreen\("customer_flags"/
        : /await requireStaff\("customers\.view"\)/,
    );
  });
});
