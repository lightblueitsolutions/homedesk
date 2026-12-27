import { expect, test } from "@playwright/test";
import { contextAs } from "./helpers";

/** An address that does not exist: our own page with one way on, at every width (DL-6224). */
const NOBODY = "00000000-0000-4000-8000-00000000dead";

for (const [who, path, button, href] of [
  ["demo.owner", "/no-such-page", "Back to Today", "/"],
  ["demo.owner", `/jobs/${NOBODY}`, "Back to Today", "/"],
  ["demo.field1", "/no-such-page", "Back to my jobs", "/field"],
] as const) {
  test(`${who} at ${path.replace(NOBODY, "…")} reads that the page isn't here`, async ({
    browser,
    baseURL,
  }) => {
    const ctx = await contextAs(browser, baseURL!, who);
    const page = await ctx.newPage();
    for (const width of [360, 768, 1280]) {
      await page.setViewportSize({ width, height: 800 });
      await page.goto(path);
      await expect(page.getByRole("heading", { name: "This page isn't here" })).toBeVisible();
      const way = page.getByRole("link", { name: button });
      await expect(way).toHaveAttribute("href", href);
      expect((await way.boundingBox())!.height).toBeGreaterThanOrEqual(44);
      expect(
        await page.evaluate(
          () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
        ),
        `no sideways scrolling at ${width}`,
      ).toBeLessThanOrEqual(0);
      if (process.env.SHOTS)
        await page.screenshot({
          path: `${process.env.SHOTS}/missing-${who}-${width}-${path.length}.png`,
        });
    }
    await page.getByRole("link", { name: button }).click();
    await expect(page.getByRole("heading", { name: "This page isn't here" })).toBeHidden();
    await ctx.close();
  });
}

test("somebody who is not signed in is sent to sign-in", async ({ page }) => {
  await page.goto("/no-such-page");
  await expect(page).toHaveURL(/sign-in/);
});
