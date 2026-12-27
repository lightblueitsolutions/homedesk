import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 §8 (DL-3300): /settings is no longer a page of its own. It opens the first
// Settings screen the person may see, or the home page when they may see none. The screens
// themselves are in routes.ts, so every gate still covers them.
test.describe("as owner", () => {
  test.use({ storageState: storageStateFor("owner") });
  test("/settings opens the first Settings screen inside the Settings menu", async ({ page }) => {
    await page.goto("/settings");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).toBe("/settings/company");
    await expect(page.getByRole("navigation", { name: "Settings menu" })).toBeVisible();
  });

  // DL-5745: a redirect inside a page waits for the page's code. By its address it is a real one.
  test("/settings by its address is answered with the redirect itself", async ({ page }) => {
    const answer = await page.request.get("/settings", { maxRedirects: 0 });
    expect(answer.status()).toBeGreaterThanOrEqual(300);
    expect(answer.status()).toBeLessThan(400);
    expect(new URL(answer.headers().location!, "http://localhost").pathname).toBe(
      "/settings/company",
    );
  });

  test("Settings in the menu opens the first Settings screen without a new page load", async ({
    page,
  }) => {
    await page.goto("/");
    await page.waitForLoadState("networkidle");
    await page.evaluate(() => Object.assign(window, { sameDocument: true }));
    await page
      .getByRole("navigation", { name: "Main menu" })
      .getByRole("button", { name: "Settings", exact: true })
      .click();
    await page.waitForURL(/\/settings\/company$/);
    await expect(page.getByRole("navigation", { name: "Settings menu" })).toBeVisible();
    expect(await page.evaluate(() => "sameDocument" in window)).toBe(true);
  });
});

test.describe("as field", () => {
  test.use({ storageState: storageStateFor("field") });
  test("/settings sends a person with no Settings screen home", async ({ page }) => {
    await page.goto("/settings");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).toBe("/");
  });
});
