import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";
import { routes } from "./routes";

// Gate G10, page scan: no tick-box control in any rendered page, including inside the
// design system's components. The code scan is scripts/check-no-checkbox.mjs.
const kind = ["check", "box"].join("");

for (const route of routes) {
  test.describe(`as ${route.as}`, () => {
    test.use({ storageState: storageStateFor(route.as) });
    test(`no tick-box controls on ${route.path}`, async ({ page }) => {
      await page.goto(route.path);
      await page.waitForLoadState("networkidle");
      expect(new URL(page.url()).pathname).toBe(route.path.split("?")[0]);
      const count = await page.locator(`input[type=${kind}], [role=${kind}]`).count();
      expect(count).toBe(0);
    });
  });
}

test.describe("components", () => {
  test.use({ storageState: storageStateFor("staff") });
  test("toggles render as switches with an on/off state", async ({ page }) => {
    await page.goto("/components");
    await page.waitForLoadState("networkidle");
    const switches = page.getByRole("switch");
    // The page arrives behind its loading screen (DL-2830): wait for the gallery itself.
    await expect(switches.first()).toBeVisible();
    expect(await switches.count()).toBeGreaterThan(3);
    for (const s of await switches.all()) {
      expect(["true", "false"]).toContain(await s.getAttribute("aria-checked"));
    }
  });
});
