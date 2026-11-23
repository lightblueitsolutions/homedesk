import { expect, test } from "@playwright/test";
import { contextAs } from "./helpers";

// Phase 1 acceptance finding A1 (company admin screens of sections 3.2, 4.1 and 13), built in
// P1-M6. These were "expected to fail" marks in known-gaps.spec.ts until the screens existed;
// they are now ordinary checks that the Owner can open each screen.

test.describe("A1: company admin screens of Phase 1 sections 3.2, 4.1 and 13", () => {
  for (const [path, heading] of [
    ["/staff", /Staff/],
    ["/staff/roles", /Roles/],
    ["/branches", /Branches/],
    ["/settings/company", /Company settings/],
    ["/activity", /Activity log/],
  ] as const) {
    test(`the Owner can open ${path}`, async ({ browser, baseURL }) => {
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
