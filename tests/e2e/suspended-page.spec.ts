import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 section 2.6: the "Subscription suspended" page is only for a suspended company's
// people (the database decides; its own tests cover the suspended case). Everyone else is sent on.
test.describe("subscription suspended page", () => {
  test("a person of a company in good standing is sent to their own page", async ({ browser }) => {
    const ctx = await browser.newContext({ storageState: storageStateFor("owner") });
    const page = await ctx.newPage();
    await page.goto("/suspended");
    await expect(page).not.toHaveURL(/\/suspended$/);
    await expect(page.getByRole("heading", { name: "Subscription suspended" })).toHaveCount(0);
    await ctx.close();
  });

  test("a signed-out visitor goes to sign-in", async ({ browser }) => {
    const ctx = await browser.newContext({ storageState: { cookies: [], origins: [] } });
    const page = await ctx.newPage();
    await page.goto("/suspended");
    await expect(page).toHaveURL(/\/sign-in/);
    await ctx.close();
  });
});
