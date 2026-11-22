import { expect, test } from "@playwright/test";
import { storageStateFor } from "../e2e/people";
import { routes, widthsFor } from "../e2e/routes";

// Gate G11: no page may scroll sideways at any width. Elements that scroll sideways inside
// themselves are printed as flagged items so the milestone report can list them.
for (const route of routes) {
  const widths = widthsFor(route);
  test.describe(`as ${route.as}`, () => {
    test.use({ storageState: storageStateFor(route.as) });
    test(`no sideways scroll on ${route.path} at ${widths.length} widths`, async ({ page }) => {
      await page.setViewportSize({ width: widths[0]!, height: 900 });
      await page.goto(route.path);
      await page.waitForLoadState("networkidle");
      expect(new URL(page.url()).pathname, "the page did not redirect away").toBe(
        route.path.split("?")[0],
      );
      const failures: string[] = [];
      const flagged = new Set<string>();
      for (const width of widths) {
        await page.setViewportSize({ width, height: 900 });
        await page.waitForTimeout(40);
        const result = await page.evaluate(() => {
          const doc = document.documentElement;
          const over: string[] = [];
          const inner: string[] = [];
          document.querySelectorAll<HTMLElement>("body *").forEach((el) => {
            const r = el.getBoundingClientRect();
            const style = getComputedStyle(el);
            if (
              style.position !== "fixed" &&
              r.width > 0 &&
              r.right > doc.clientWidth + 0.5 &&
              style.visibility !== "hidden"
            ) {
              over.push(`${el.tagName.toLowerCase()}.${String(el.className).split(" ")[0]}`);
            }
            if (/(auto|scroll)/.test(style.overflowX) && el.scrollWidth > el.clientWidth + 1) {
              inner.push(`${el.tagName.toLowerCase()}.${String(el.className).split(" ")[0]}`);
            }
          });
          return {
            scrollWidth: doc.scrollWidth,
            client: doc.clientWidth,
            over: over.slice(0, 5),
            inner,
          };
        });
        if (result.scrollWidth > result.client) {
          failures.push(
            `${width}px: page is ${result.scrollWidth}px wide (${result.over.join(", ")})`,
          );
        }
        result.inner.forEach((i) => flagged.add(`${width}px ${i}`));
      }
      if (flagged.size)
        console.log(
          `FLAGGED inner sideways scroll on ${route.path}:\n  ${[...flagged].join("\n  ")}`,
        );
      expect(failures, failures.join("\n")).toEqual([]);
    });
  });
}
