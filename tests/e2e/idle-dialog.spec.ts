import { expect, test, type Page } from "@playwright/test";
import { storageStateFor, type Who } from "./people";

// The idle sign-out dialog lives in the top bar's account area. It must cover the whole screen,
// above the left menu and every page layer, with "Stay signed in" pressable (DL-2010; PR 108
// review N1: it used to be boxed inside the 52px bar).

async function openIdleDialog(page: Page) {
  const dialog = page.getByRole("dialog");
  // The clock is under the test's control: move it on in 30-second steps until the warning shows
  // (it shows in the last minute before the sign-out, whatever the company's idle time is).
  for (let i = 0; i < 2 * 8 * 60 && !(await dialog.isVisible()); i++) {
    await page.clock.fastForward(30_000);
  }
  await expect(dialog).toBeVisible();
  return dialog;
}

async function expectFullScreen(page: Page) {
  const view = page.viewportSize()!;
  const stay = page.getByRole("button", { name: "Stay signed in" });
  await expect(stay).toBeVisible();
  const box = (await page.getByRole("dialog").boundingBox())!;
  expect(box.y).toBeGreaterThanOrEqual(0);
  expect(box.x).toBeGreaterThanOrEqual(0);
  expect(box.y + box.height).toBeLessThanOrEqual(view.height);
  expect(box.x + box.width).toBeLessThanOrEqual(view.width);
  const hits = await page.evaluate(
    ({ w, h }) => {
      const scrim = document.querySelector(".hd-dialog-scrim");
      const at = (x: number, y: number) => {
        const e = document.elementFromPoint(x, y);
        return !!(scrim && e && scrim.contains(e));
      };
      const s = scrim?.getBoundingClientRect();
      return {
        corners: [at(2, 2), at(w - 3, 2), at(2, h - 3), at(w - 3, h - 3)],
        size: s ? [Math.round(s.width), Math.round(s.height)] : null,
      };
    },
    { w: view.width, h: view.height },
  );
  // The dimmed layer covers the whole screen, including the left menu, so the page is blocked.
  expect(hits.size).toEqual([view.width, view.height]);
  expect(hits.corners).toEqual([true, true, true, true]);
  // The button is the thing a tap on it reaches.
  const b = (await stay.boundingBox())!;
  const reached = await page.evaluate(
    ({ x, y }) => document.elementFromPoint(x, y)?.closest("button")?.textContent ?? null,
    { x: b.x + b.width / 2, y: b.y + b.height / 2 },
  );
  expect(reached).toContain("Stay signed in");
  await stay.click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
}

const cases: { who: Exclude<Who, "nobody">; path: string }[] = [
  { who: "owner", path: "/" },
  { who: "field", path: "/field" },
];

for (const { who, path } of cases) {
  test.describe(`idle sign-out dialog as ${who}`, () => {
    test.use({ storageState: storageStateFor(who) });
    for (const width of [360, 1280]) {
      test(`covers the whole screen on ${path} at ${width}px`, async ({ page }) => {
        await page.clock.install();
        await page.setViewportSize({ width, height: 800 });
        await page.goto(path);
        await page.waitForLoadState("networkidle");
        await openIdleDialog(page);
        await expectFullScreen(page);
      });
    }
  });
}
