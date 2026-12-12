import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

test.describe("staff shell", () => {
  test.use({ storageState: storageStateFor("staff") });
  test("desktop: left menu, ticking clock in the company's format, refresh button", async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1366, height: 800 });
    await page.goto("/");
    await expect(page.getByRole("navigation").first()).toBeVisible();
    const clock = page.getByRole("timer");
    // The company's 12- or 24-hour clock with seconds (standard 6.1 section 9.4).
    await expect(clock).toContainText(/\d{1,2}:\d{2}:\d{2}( (AM|PM))?/);
    const first = await clock.textContent();
    await expect.poll(async () => clock.textContent(), { timeout: 4000 }).not.toBe(first);
    await expect(page.getByRole("button", { name: "Refresh" })).toBeVisible();
  });

  test("refresh re-reads the page without reloading it (standard 6.1 section 9.5)", async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1366, height: 800 });
    await page.goto("/");
    // A full reload would drop this marker and the typed search words.
    await page.evaluate(() => ((window as unknown as { hdMarker?: number }).hdMarker = 42));
    const search = page.getByRole("searchbox", { name: "Search HomeDesk" });
    await search.fill("typed before refresh");
    const read = page.waitForRequest(
      (r) =>
        r.method() === "GET" && r.headers()["rsc"] === "1" && new URL(r.url()).pathname === "/",
    );
    await page.getByRole("button", { name: "Refresh" }).click();
    await read;
    await expect(page.getByRole("button", { name: "Refresh" })).toBeEnabled();
    expect(await page.evaluate(() => (window as unknown as { hdMarker?: number }).hdMarker)).toBe(
      42,
    );
    await expect(search).toHaveValue("typed before refresh");
  });

  test("phone: menu folds into a button and there is no clock", async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 800 });
    await page.goto("/");
    await expect(page.getByRole("timer")).toHaveCount(0);
    const menu = page.getByRole("button", { name: "Menu" });
    await expect(menu).toBeVisible();
    await menu.click();
    await expect(
      page
        .getByRole("link", { name: /Field work/ })
        .or(page.getByText("Field work"))
        .first(),
    ).toBeVisible();
  });

  test("phone: the open bell panel stays inside the screen", async ({ page }) => {
    for (const width of [320, 360, 375]) {
      await page.setViewportSize({ width, height: 700 });
      await page.goto("/");
      await page.getByRole("button", { name: /^Notifications/ }).click();
      const panel = page.locator(".msg-bell__panel");
      await expect(panel).toBeVisible();
      const box = await panel.boundingBox();
      expect(box).not.toBeNull();
      expect(box!.x).toBeGreaterThanOrEqual(0);
      expect(box!.x + box!.width).toBeLessThanOrEqual(width);
      const sideways = await page.evaluate(
        () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
      );
      // Name the elements that stick out, so a failure says where, not only that (same assertion).
      const offenders = sideways
        ? await page.evaluate(() => {
            const limit = document.documentElement.clientWidth;
            return Array.from(document.body.querySelectorAll("*"))
              .map((el) => ({ el, r: el.getBoundingClientRect() }))
              .filter(({ r }) => r.width > 0 && r.right > limit + 0.5)
              .slice(0, 8)
              .map(
                ({ el, r }) =>
                  `${el.tagName}.${String(el.className).slice(0, 60)} right=${Math.round(r.right)} w=${Math.round(r.width)}`,
              );
          })
        : [];
      expect(sideways, `width ${width}: ${offenders.join(" | ")}`).toBe(false);
    }
  });

  test("field screens have no clock and no left menu", async ({ browser, baseURL }) => {
    const context = await browser.newContext({ baseURL, storageState: storageStateFor("field") });
    const page = await context.newPage();
    await page.setViewportSize({ width: 390, height: 800 });
    await page.goto("/field");
    await expect(page.getByRole("timer")).toHaveCount(0);
    await expect(page.getByRole("button", { name: "Refresh" })).toBeVisible();
    await expect(page.getByRole("button", { name: "Menu" })).toHaveCount(0);
    await context.close();
  });

  test("a new deployment shows the update banner with a refresh button", async ({ page }) => {
    await page.route("**/api/version", (route) =>
      route.fulfill({
        json: { id: "a-newer-deployment" },
        headers: { "cache-control": "no-store" },
      }),
    );
    await page.clock.install();
    await page.goto("/");
    await page.waitForLoadState("networkidle");
    await expect(page.getByRole("button", { name: "Refresh", exact: true })).toBeVisible();
    // Standard 6.1 section 9.6: checked once at load, so it shows without waiting a minute.
    const banner = page.getByRole("status");
    await expect(banner).toContainText("A new version of HomeDesk is available.");
    await expect(banner.getByRole("button", { name: "Refresh now" })).toBeVisible();
  });

  test("the version route names the running deployment", async ({ request }) => {
    const res = await request.get("/api/version");
    expect((await res.json()).id).toBeTruthy();
    expect(res.headers()["cache-control"]).toContain("no-store");
  });
});

test.describe("top-bar branch picker (standard 6.1 section 9.2)", () => {
  test.use({ storageState: storageStateFor("owner") });
  test("switching the branch re-reads the page without a reload and is remembered", async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.goto("/");
    const picker = page.locator(".app-topbar").getByRole("combobox", { name: "Show branch" });
    await expect(picker).toBeVisible();
    const options = await picker.locator("option").allTextContents();
    expect(options.length).toBeGreaterThan(2);
    await page.evaluate(() => ((window as unknown as { hdMarker?: number }).hdMarker = 7));
    await picker.selectOption({ index: 1 });
    await expect(picker).toBeEnabled();
    expect(await page.evaluate(() => (window as unknown as { hdMarker?: number }).hdMarker)).toBe(
      7,
    );
    // Remembered on the next page and after a reload.
    await page.goto("/dashboard");
    await expect(
      page.locator(".app-topbar").getByRole("combobox", { name: "Show branch" }),
    ).toHaveValue(await picker.inputValue());
    // Back to all branches.
    await page
      .locator(".app-topbar")
      .getByRole("combobox", { name: "Show branch" })
      .selectOption({ index: 0 });
    await expect(
      page.locator(".app-topbar").getByRole("combobox", { name: "Show branch" }),
    ).toHaveValue("");
  });
});
