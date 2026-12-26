import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";
import { routes } from "./routes";

// Gate G12: zero serious or critical findings on every visited route. The same visit checks that the
// page's own rules on where scripts come from refuse nothing the page needs (DL-5255).
for (const route of routes) {
  test.describe(`as ${route.as}`, () => {
    test.use({ storageState: storageStateFor(route.as) });
    for (const width of [390, 1280]) {
      test(`accessibility on ${route.path} at ${width}px`, async ({ page }) => {
        const refused: string[] = [];
        page.on("console", (m) => {
          if (/content security policy/i.test(m.text())) refused.push(m.text());
        });
        await page.setViewportSize({ width, height: 900 });
        await page.goto(route.path);
        await page.waitForLoadState("networkidle");
        expect(new URL(page.url()).pathname).toBe(route.path.split("?")[0]);
        const results = await new AxeBuilder({ page }).analyze();
        const bad = results.violations.filter(
          (v) => v.impact === "serious" || v.impact === "critical",
        );
        expect(
          bad.map(
            (v) =>
              `${v.id}: ${v.nodes
                .map((n) => n.target.join(" "))
                .slice(0, 3)
                .join(" | ")}`,
          ),
        ).toEqual([]);
        expect(refused).toEqual([]);
      });
    }
  });
}
