import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

// Promises about what the product does not do. Nothing breaks when one of them is given up by accident,
// so each has its own line here.

describe("standing promises", () => {
  it("the pages run in Mumbai only (P1B-198)", () => {
    expect(JSON.parse(readFileSync("vercel.json", "utf8")).regions).toEqual(["bom1"]);
  });

  it("the search looks at orders and customers only, which no plan switches off (P4-039)", () => {
    const page = readFileSync("src/app/(staff)/search/page.tsx", "utf8");
    const asked = [...page.matchAll(/\.(?:rpc|from)\("(\w+)"/g)].map((m) => m[1]);
    expect(asked).toEqual(["find_orders"]);
    const parts = [...page.matchAll(/from "@\/modules\/([\w-]+)\//g)].map((m) => m[1]);
    expect([...new Set(parts)].sort()).toEqual(["customers", "jobs"]);
  });

  it("outside programs have no door to the reports; the AI connection has its own switch (P2-183)", () => {
    // A new folder here is a new way in: decide who may use it, then add it to the list.
    expect(readdirSync("src/app/api").sort()).toEqual(
      "access auth b cron customers export field health l locate matching mcp me notifications offline platform rate settings staff-photo track version".split(
        " ",
      ),
    );
  });
});
