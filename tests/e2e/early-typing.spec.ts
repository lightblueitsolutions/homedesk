import { expect, test, type Page } from "@playwright/test";
import { isLive } from "./live";
import { storageStateFor, testPassword } from "./people";

// What a person types, picks or sends in the first moment after a page opens, before the
// page's code has started, must reach the screen (DL-3000). Each test holds the page's code
// back, fills the form the way a fast person would, then lets the code run.
test.describe.configure({ mode: "serial" });

/** Opens a page with its code held back. Call the returned function to let it run. */
async function openBeforeCode(page: Page, url: string): Promise<() => Promise<void>> {
  let release!: () => void;
  const gate = new Promise<void>((resolve) => (release = resolve));
  // Only the page's code: stylesheets must arrive, or the page never shows its boxes.
  await page.route("**/_next/static/chunks/*.js", async (route) => {
    await gate;
    await route.continue();
  });
  await page.goto(url, { waitUntil: "commit" });
  return async () => {
    release();
    await page.waitForLoadState("load");
  };
}

test.describe("typing before the page is ready", () => {
  test("sign-in: username and password typed and sent with Enter are kept, never put in the address", async ({
    page,
  }) => {
    const addresses: string[] = [];
    page.on("framenavigated", (f) => {
      if (f === page.mainFrame()) addresses.push(f.url());
    });
    const go = await openBeforeCode(page, "/sign-in");
    await page.locator("#username").fill("demo.verifier");
    await page.locator("#password").fill(testPassword());
    expect(await isLive(page.locator("#username"))).toBe(false);
    await page.locator("#password").press("Enter");
    await go();
    await page.waitForURL((u) => u.pathname !== "/sign-in", { timeout: 20_000 });
    for (const a of addresses) {
      expect(a).not.toContain("password=");
      expect(a).not.toContain(encodeURIComponent(testPassword()));
    }
  });

  test.describe("signed in", () => {
    test.use({ storageState: storageStateFor("staff") });

    test("new lead: mobile, name and the chosen list item typed early are saved", async ({
      page,
    }) => {
      const mobile = `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;
      const go = await openBeforeCode(page, "/leads/new");
      const mobileBox = page.getByRole("textbox", { name: "Mobile", exact: true });
      await mobileBox.fill(mobile);
      await page.getByRole("textbox", { name: "Name", exact: true }).fill("Early Typist");
      const interestedIn = page.getByLabel("Interested in");
      const firstWorkspace = await interestedIn.locator("option").nth(1).getAttribute("value");
      await interestedIn.selectOption(firstWorkspace!);
      expect(await isLive(mobileBox)).toBe(false);
      await go();
      await expect.poll(() => isLive(mobileBox)).toBe(true);
      // A redraw of the form (the save button's own busy state) must not empty the boxes.
      await page.getByRole("button", { name: "Add lead" }).click();
      await page.waitForURL(/\/leads\/[0-9a-f-]{36}$/);
      await expect(page.getByText("Early Typist").first()).toBeVisible();
    });

    test("new order: what is typed in a part whose code comes later stays (DL-6240)", async ({
      page,
    }) => {
      // The page's own code runs; the code of its later parts is held back.
      const html = await (await page.request.get("/jobs/new")).text();
      let release!: () => void;
      const gate = new Promise<void>((resolve) => (release = resolve));
      await page.route("**/_next/static/chunks/*.js", async (route) => {
        const file = route.request().url().split("/").at(-1)!.split("?")[0]!;
        if (!html.includes(file)) await gate;
        await route.continue();
      });
      await page.goto("/jobs/new", { waitUntil: "commit" });
      const line1 = page.getByRole("textbox", { name: "Address line 1" });
      const city = page.getByRole("textbox", { name: "City" });
      const mobile = page.getByRole("textbox", { name: "Mobile", exact: true });
      await line1.fill("12 Early Road");
      await expect.poll(() => isLive(mobile)).toBe(true);
      expect(await isLive(line1)).toBe(false);
      // Each of these draws the form again while the address is still waiting for its code.
      await mobile.fill("9812345670");
      const name = page.getByRole("textbox", { name: "Name", exact: true });
      await name.fill("Early Typist");
      await expect(line1).toHaveValue("12 Early Road");
      await city.fill("Kochi");
      release();
      await expect.poll(() => isLive(line1)).toBe(true);
      await name.fill("Early Typist Two");
      await expect(line1).toHaveValue("12 Early Road");
      await expect(city).toHaveValue("Kochi");
      await expect(mobile).toHaveValue(/98123\s?45670/);
    });

    test("new lead: a slow device keeps every box typed early", async ({ page }) => {
      // On a slow device React takes over the form bit by bit. Handing the text over half way lost
      // boxes in many loads, not all (DL-5503), so this tries three times.
      const cdp = await page.context().newCDPSession(page);
      await cdp.send("Emulation.setCPUThrottlingRate", { rate: 5 });
      for (let load = 1; load <= 3; load += 1) {
        const go = await openBeforeCode(page, "/leads/new");
        const box = (name: string) => page.getByRole("textbox", { name, exact: true });
        await box("Mobile").fill("9812345678");
        await box("Name").fill("Slow Device");
        await box("Notes").fill("Ring twice");
        const interestedIn = page.getByLabel("Interested in");
        await interestedIn.selectOption({ index: 1 });
        await go();
        await expect.poll(() => isLive(box("Mobile")), { timeout: 20_000 }).toBe(true);
        // Typing one more letter makes the form redraw: a box the screen never heard of empties.
        await page.waitForTimeout(500);
        await box("Area").fill(`Area ${load}`);
        await expect(box("Area")).toHaveValue(`Area ${load}`);
        await expect(box("Mobile")).toHaveValue("9812345678");
        await expect(box("Name")).toHaveValue("Slow Device");
        await expect(box("Notes")).toHaveValue("Ring twice");
        await expect(interestedIn).not.toHaveValue("");
        await page.unrouteAll({ behavior: "ignoreErrors" });
      }
    });

    test("lead import: a file picked before the page is ready is read", async ({ page }) => {
      const fileName = `early-pick-${Date.now()}.csv`;
      const body = Buffer.from("Mobile,Name\n9000000001,Early One\n9000000002,Early Two\n");
      const go = await openBeforeCode(page, "/leads/import");
      await page
        .getByLabel("File")
        .setInputFiles({ name: fileName, mimeType: "text/csv", buffer: body });
      await go();
      await expect(page.getByText(`Match the columns of ${fileName} (2 rows)`)).toBeVisible();
    });

    test("a switch pressed before the page is ready acts once", async ({ page }) => {
      const go = await openBeforeCode(page, "/customers");
      const more = page.getByRole("switch", { name: "More filters" });
      await more.click();
      await more.click(); // nothing seemed to happen, so people press again
      expect(await isLive(more)).toBe(false);
      await expect(more).toHaveAttribute("data-early-press", "");
      await expect(more).toHaveAttribute("aria-checked", "false");
      await go();
      await expect(more).toHaveAttribute("aria-checked", "true");
      await expect(more).not.toHaveAttribute("data-early-press");
    });

    test("a slow device: every early press acts, and a save pressed three times saves once", async ({
      page,
    }) => {
      const cdp = await page.context().newCDPSession(page);
      await cdp.send("Emulation.setCPUThrottlingRate", { rate: 5 });
      for (let load = 1; load <= 3; load += 1) {
        const go = await openBeforeCode(page, "/customers");
        await page.getByRole("switch", { name: "More filters" }).click();
        await go();
        await expect(page.getByRole("switch", { name: "More filters" })).toHaveAttribute(
          "aria-checked",
          "true",
          { timeout: 20_000 },
        );
        await page.unrouteAll({ behavior: "ignoreErrors" });
      }
      const mobile = `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;
      const saves: string[] = [];
      page.on("request", (r) => {
        if (r.method() === "POST" && r.headers()["next-action"] && r.postData()?.includes(mobile))
          saves.push(r.url());
      });
      const go = await openBeforeCode(page, "/leads/new");
      await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(mobile);
      await page.getByRole("textbox", { name: "Name", exact: true }).fill("Early Presser");
      await page.getByLabel("Interested in").selectOption({ index: 1 });
      const add = page.getByRole("button", { name: "Add lead" });
      for (let i = 0; i < 3; i += 1) await add.click();
      await go();
      await page.waitForURL(/\/leads\/[0-9a-f-]{36}$/, { timeout: 30_000 });
      expect(saves).toHaveLength(1);
    });
  });

  test.describe("signed in as the owner", () => {
    test.use({ storageState: storageStateFor("owner") });

    test("a switch pressed before the page is ready turns, once", async ({ page }) => {
      // Seen in CI on 26 Dec 2026: a press on this switch in the first moment did nothing (DL-5505).
      const go = await openBeforeCode(page, "/settings/jobs");
      const sw = page.getByRole("switch", { name: "Only the assigned field person" });
      const before = await sw.getAttribute("aria-checked");
      const after = before === "true" ? "false" : "true";
      await sw.click();
      expect(await isLive(sw)).toBe(false);
      await go();
      await expect(sw).toHaveAttribute("aria-checked", after);
      // Still so a little later: it was turned once, not there and back. Nothing is saved here.
      await page.waitForTimeout(1000);
      await expect(sw).toHaveAttribute("aria-checked", after);
      await sw.click();
      await expect(sw).toHaveAttribute("aria-checked", before!);
    });
  });
});
