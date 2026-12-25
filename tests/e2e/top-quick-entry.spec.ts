import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Quick Entry buttons in the top bar of every page (Ibrahim, 19 Dec 2026, DL-5100). The demo
// button "Repeat order" (Pharmacy delivery) is switched on in the branches offering that workspace.
const NAME = "Repeat order (Pharmacy delivery)";

test.describe("top bar Quick Entry: people who may make first entries", () => {
  test.use({ storageState: storageStateFor("owner") });

  for (const path of ["/", "/customers", "/settings"]) {
    test(`shows on ${path} and opens the entry`, async ({ page }) => {
      await page.setViewportSize({ width: 1440, height: 900 });
      await page.goto(path);
      // Settings has no page of its own: it sends the person on to their first Settings screen a moment
      // after the frame shows, with a full page load. Wait for that screen, or the load lands in the
      // middle of the test and takes the open entry with it (seen in CI, 25 Dec 2026).
      if (path === "/settings") await page.waitForURL(/\/settings\/[a-z-]+$/);
      const button = page.locator(".app-topbar").getByRole("button", { name: NAME });
      await expect(button).toBeVisible();
      await expect(button).toContainText("Repeat order");
      // The app must be running before a tap can open anything (no click before hydration).
      await expect(page.locator(".app-main[data-running]")).toHaveCount(1);
      const dialog = page.getByRole("dialog").filter({ hasText: "Repeat order" });
      await expect(async () => {
        if (!(await dialog.isVisible())) await button.click();
        await expect(dialog).toBeVisible({ timeout: 1000 });
      }).toPass({ timeout: 10000 });
      await dialog.getByRole("button", { name: "Close" }).first().click();
      await expect(dialog).toHaveCount(0);
    });
  }

  for (const width of [320, 390, 768, 1024, 1280]) {
    test(`fits the bar with no sideways scroll at ${width}px`, async ({ page }) => {
      await page.setViewportSize({ width, height: 800 });
      await page.goto("/");
      const button = page.locator(".app-topbar").getByRole("button", { name: NAME });
      await expect(button).toBeVisible();
      const box = await button.boundingBox();
      expect(box!.x + box!.width).toBeLessThanOrEqual(width);
      expect(
        await page.evaluate(
          () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
        ),
      ).toBe(false);
    });
  }
});

// Field staff may make first entries too (built-in role), so they see it on the phone.
test.describe("top bar Quick Entry: field staff on a phone", () => {
  test.use({ storageState: storageStateFor("field") });
  test("shows as a large coloured button", async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 800 });
    await page.goto("/");
    const button = page.locator(".app-topbar").getByRole("button", { name: NAME });
    await expect(button).toBeVisible();
    const box = await button.boundingBox();
    expect(box!.height).toBeGreaterThanOrEqual(44);
  });
});
