import { expect, test } from "@playwright/test";
import { contextAs } from "./helpers";

// Phase 1 acceptance (T12): requirements the run found NOT built yet. Each is marked as an
// expected failure, so the suite stays green while the gap is open and turns red ("expected to
// fail, but passed") the day it is built, as a reminder to remove the mark. See
// docs/acceptance/phase-1.md, finding A1.

test.describe("A1: company admin screens of Phase 1 section 4.1 and 13", () => {
  for (const [path, heading] of [
    ["/staff", /Staff/],
    ["/settings/roles", /Roles/],
    ["/settings/branches", /Branches/],
    ["/activity", /Activity log/],
  ] as const) {
    test(`the Owner can open ${path}`, async ({ browser, baseURL }) => {
      test.fail(
        true,
        "A1: not built yet (High). Needs a build thread; Tier C (login and permissions).",
      );
      const ctx = await contextAs(browser, baseURL!, "demo.owner");
      const page = await ctx.newPage();
      const res = await page.goto(path);
      expect(res?.status()).toBe(200);
      await expect(page.getByRole("heading", { level: 1, name: heading })).toBeVisible({
        timeout: 3000,
      });
      await ctx.close();
    });
  }
});
