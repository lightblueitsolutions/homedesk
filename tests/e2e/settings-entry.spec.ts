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
});

test.describe("as field", () => {
  test.use({ storageState: storageStateFor("field") });
  test("/settings sends a person with no Settings screen home", async ({ page }) => {
    await page.goto("/settings");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).toBe("/");
  });
});
