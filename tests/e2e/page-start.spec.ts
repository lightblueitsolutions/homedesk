import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// While a page starts, nothing below its title may move: a finger already on a switch or a button
// would press something else (DL-5505). Each page is measured with its code held back, and again
// once it is running with its title in the top bar.
test.use({ storageState: storageStateFor("owner") });

const PAGES = [
  "/",
  "/customers",
  "/leads",
  "/complaints",
  "/follow-ups",
  "/jobs",
  "/jobs/batches",
  "/ratings",
  "/announcements",
  "/money/cash",
  "/money/due",
  "/money/pay-later",
  "/reports/campaigns",
  "/earnings/rules",
  "/staff",
  "/staff/roles",
  "/branches",
  "/me",
  "/settings/company",
  "/settings/jobs",
  "/settings/notifications",
  "/settings/workspaces",
];

for (const width of [950, 1366]) {
  test(`nothing below the title moves while a page starts, ${width}px`, async ({ page }) => {
    test.setTimeout(180_000);
    await page.setViewportSize({ width, height: 900 });
    // Where the first thing below the title is laid out. Not where it is drawn: a page also fades
    // in with a short slide of its own.
    const top = () =>
      page.evaluate(() => {
        const host = document.querySelector(".app-content .hd-page-head-host");
        let next = host?.nextElementSibling ?? null;
        while (next instanceof HTMLElement && next.offsetHeight === 0)
          next = next.nextElementSibling;
        let y = 0;
        for (let el = next as HTMLElement | null; el; el = el.offsetParent as HTMLElement | null)
          y += el.offsetTop;
        return y;
      });
    const moved: string[] = [];
    let measured = 0;
    for (const path of PAGES) {
      let release!: () => void;
      const gate = new Promise<void>((resolve) => (release = resolve));
      await page.route("**/_next/static/chunks/*.js", async (route) => {
        await gate;
        await route.continue();
      });
      await page.goto(path, { waitUntil: "commit" });
      // The page's parts arrive hidden and are shown together: wait until they take up room.
      await expect.poll(top, { message: path }).toBeGreaterThan(0);
      await page.evaluate(() => document.fonts.ready);
      const before = await top();
      release();
      await expect(page.locator(".app-topbar__heading-title")).toBeAttached();
      await page.waitForTimeout(300);
      const after = await top();
      measured += 1;
      if (Math.abs(before - after) > 1) moved.push(`${path}: ${before} to ${after}`);
      await page.unrouteAll({ behavior: "ignoreErrors" });
    }
    expect(moved).toEqual([]);
    expect(measured, "pages measured").toBe(PAGES.length);
  });
}
