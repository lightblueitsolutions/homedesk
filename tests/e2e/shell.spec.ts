import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

test.describe("staff shell", () => {
  test.use({ storageState: storageStateFor("staff") });
  test("desktop: left menu, ticking 12-hour clock, refresh button", async ({ page }) => {
    await page.setViewportSize({ width: 1366, height: 800 });
    await page.goto("/");
    await expect(page.getByRole("navigation").first()).toBeVisible();
    const clock = page.getByRole("timer");
    await expect(clock).toContainText(/\d{1,2}:\d{2}:\d{2} (AM|PM)/);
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

  // The width is read while the browser is still telling the page about its new size, before any
  // script can react: what is drawn first must fit too (DL-5614).
  test("a wide window that becomes a phone's width fits from the first moment", async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1280, height: 800 });
    await page.goto("/");
    await expect(page.getByRole("timer")).toContainText(/\d{1,2}:\d{2}:\d{2} (AM|PM)/);
    await page.evaluate(() => {
      const at = window as unknown as { hdFirst?: Promise<number[]> };
      at.hdFirst = new Promise((done) =>
        window.addEventListener(
          "resize",
          () => {
            const d = document.documentElement;
            done([d.clientWidth, d.scrollWidth]);
          },
          { once: true, capture: true },
        ),
      );
    });
    await page.setViewportSize({ width: 360, height: 800 });
    const [screen, needed] = await page.evaluate(
      () => (window as unknown as { hdFirst: Promise<number[]> }).hdFirst,
    );
    expect(screen).toBe(360);
    expect(needed).toBeLessThanOrEqual(360);
    await expect(page.getByRole("timer")).toHaveCount(0);
  });

  // Between a tablet and a wide screen the title is in the top bar and nowhere else: found on the
  // live site as "Tod / ay" at 950 px and as nothing at all at 900 px (DL-5615).
  test("the page's title is whole in the top bar on small laptop screens", async ({ page }) => {
    await page.setViewportSize({ width: 1280, height: 800 });
    await page.goto("/");
    const title = page.locator(".app-topbar__heading-title");
    await expect(title).toHaveText("Today");
    for (const width of [900, 950, 1000, 1100, 1179, 1180]) {
      await page.setViewportSize({ width, height: 800 });
      const seen = await title.evaluate((e) => {
        const slot = (e.closest(".app-topbar__title") as HTMLElement).getBoundingClientRect();
        const box = e.getBoundingClientRect();
        return { cut: e.scrollWidth > e.clientWidth + 1, height: box.height, slot: slot.width };
      });
      expect(seen.slot, `room for the title at ${width}px`).toBeGreaterThanOrEqual(120);
      expect(seen.cut, `title cut at ${width}px`).toBe(false);
      expect(seen.height, `title on one line at ${width}px`).toBeLessThan(30);
    }
  });

  test("the New first entry button keeps its height above a long menu", async ({ page }) => {
    for (const height of [900, 800, 600]) {
      await page.setViewportSize({ width: 1280, height });
      await page.goto("/");
      const box = await page.getByRole("button", { name: "New first entry" }).boundingBox();
      expect(box?.height, `window ${height}px high`).toBeGreaterThanOrEqual(32);
    }
  });

  test("the search page without words asks for some", async ({ page }) => {
    await page.goto("/search");
    await expect(page.getByRole("heading", { level: 1 })).toHaveText("Search");
    await expect(page.getByText("Type at least 2 letters or numbers")).toBeVisible();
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
    await page.setViewportSize({ width: 1720, height: 900 });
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
    // The page's own data follows, and its own choice still lists every location.
    const name = options[1]!;
    const own = page.locator("select.today-branch");
    await expect(own.locator("option:checked")).toHaveText(name);
    expect(await own.locator("option").count()).toBe(options.length);
    // "All" on the page itself wins over the pick, on that page only.
    await own.selectOption({ index: 0 });
    await expect(page).toHaveURL(/\?b=all$/);
    await expect(own).toBeEnabled();
    expect(await own.locator("option").count()).toBe(options.length);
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

  test("on a low screen the picker in the menu does not squeeze the New button", async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1500, height: 600 });
    await page.goto("/");
    await expect(
      page.locator(".rail-menu").getByRole("combobox", { name: "Show branch" }),
    ).toBeVisible();
    const box = await page.locator(".rail-menu__create").boundingBox();
    expect(box!.height).toBeGreaterThanOrEqual(32);
  });

  // The fullest bar a company can make: long location names, a long Quick Entry name and one more
  // icon beside the page's own buttons. Everything stays inside the screen and the title is not
  // covered, at the widths where a part of the bar comes in.
  test("the fullest top bar stays inside the screen and covers no title", async ({ page }) => {
    await page.goto("/");
    const bar = page.locator(".app-topbar");
    await expect(bar.locator(".app-topquick__label").first()).toBeAttached();
    await expect(bar.locator(".app-topbar__heading-title")).toBeAttached();
    await page.evaluate(() => {
      const long = "Thiruvananthapuram Medical College Junction";
      document
        .querySelectorAll(".app-topbar .app-branch-picker option")
        .forEach((o) => (o.textContent = long));
      const quick = document.querySelector(".app-topbar .app-topquick__label")!;
      quick.textContent = "Emergency Home Visit";
      const bell = document.querySelector(
        ".app-topbar__end .app-icon-btn, .app-topbar__end button",
      )!;
      bell.parentElement!.insertBefore(bell.cloneNode(true), bell);
    });
    for (const width of [
      1280, 1366, 1440, 1499, 1500, 1535, 1536, 1599, 1600, 1699, 1700, 1720, 1859, 1860, 1939,
      1940,
    ]) {
      await page.setViewportSize({ width, height: 900 });
      const at = await page.evaluate(() => {
        const box = (el: Element) => el.getBoundingClientRect();
        const text = (el: Element) => {
          const range = document.createRange();
          range.selectNodeContents(el);
          return range.getBoundingClientRect();
        };
        const bar = document.querySelector(".app-topbar")!;
        const end = document.querySelector(".app-topbar__end")!;
        const title = document.querySelector(".app-topbar__heading-title")!;
        const next = document.querySelector(
          ".app-topbar .app-topquick, .app-topbar__page-actions",
        )!;
        return {
          screen: document.documentElement.clientWidth,
          end: Math.max(box(end).right, box(end.lastElementChild!).right, box(bar).right),
          titleWidth: text(title).width,
          titleEnd: text(title).right,
          next: Math.min(box(next).left, box(end).left),
        };
      });
      expect.soft(at.end, `right end at ${width}`).toBeLessThanOrEqual(at.screen + 0.5);
      expect(at.titleWidth, `title at ${width}`).toBeGreaterThan(30);
      // With some room to spare: a letter is a little wider on another computer.
      expect.soft(at.titleEnd + 4, `title covered at ${width}`).toBeLessThanOrEqual(at.next);
    }
  });
});
