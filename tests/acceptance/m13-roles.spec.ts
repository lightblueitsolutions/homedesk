import { expect, test, type Page } from "@playwright/test";
import { routes } from "../e2e/routes";
import { contextAs, sql } from "./helpers";

// Final checks (M13): every page as every role at three widths, and every button of every page pressed
// once while nothing can be saved, as when the connection drops at that moment. A page a role may not
// open has to say so in the product's own words; it never breaks.

// Nothing here changes a record, so the parts may run beside each other.
test.describe.configure({ mode: "parallel" });

const WIDTHS = [1280, 768, 360];
const PEOPLE = [
  "demo.owner",
  "demo.manager",
  "demo.reception",
  "demo.cashier",
  "demo.verifier",
  "demo.field1",
] as const;

const paths = [
  ...new Set(
    routes.filter((r) => r.as !== "nobody" && !/platform|support/.test(r.as)).map((r) => r.path),
  ),
];

/** What a person must never read: computer words, or a text key that has no text. */
const NOT_WORDS =
  /\bundefined\b|\bNaN\b|\[object Object\]|\bInvalid Date\b|\b(?:jobs|money|field|reports|customers|settings|staff|common)\.[a-z]\w*\.[a-z]\w+/;

function listen(page: Page): string[] {
  const seen: string[] = [];
  page.on("pageerror", (e) => seen.push(`error: ${e.message.slice(0, 200)}`));
  page.on("response", (r) => {
    if (r.status() >= 500) seen.push(`${r.status()} ${r.url().replace(/^https?:\/\/[^/]+/, "")}`);
  });
  page.on("console", (m) => {
    if (m.type() === "error" && !/Failed to load resource|ERR_INTERNET_DISCONNECTED/.test(m.text()))
      seen.push(`console: ${m.text().slice(0, 200)}`);
  });
  page.on("dialog", (d) => void d.accept());
  return seen;
}

async function open(page: Page, path: string) {
  await page.goto(path);
  await page.waitForLoadState("networkidle").catch(() => {});
}

for (const who of PEOPLE) {
  test(`every page opens or says no as ${who}, at three widths`, async ({ browser, baseURL }) => {
    test.setTimeout(900_000);
    const ctx = await contextAs(browser, baseURL!, who);
    const page = await ctx.newPage();
    const seen = listen(page);
    const bad: string[] = [];
    for (const path of paths) {
      seen.length = 0;
      await page.setViewportSize({ width: 1280, height: 900 });
      await open(page, path);
      for (const width of WIDTHS) {
        await page.setViewportSize({ width, height: 900 });
        await page.waitForTimeout(40);
        const over = await page.evaluate(
          () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
        );
        if (over > 0) bad.push(`${path} at ${width}: ${over}px too wide`);
      }
      const text = await page.locator("body").innerText();
      if (text.trim().length < 20) bad.push(`${path}: empty`);
      const word = NOT_WORDS.exec(text);
      if (word) bad.push(`${path}: shows "${word[0]}"`);
      for (const s of new Set(seen)) bad.push(`${path}: ${s}`);
    }
    await ctx.close();
    expect(bad, bad.join("\n")).toEqual([]);
  });
}

const PART = 8;
const pressable = paths.filter((p) => !p.includes("sign-in"));

for (const who of ["demo.owner", "demo.manager", "demo.cashier", "demo.field1"] as const) {
  for (let from = 0; from < pressable.length; from += PART)
    test(`every button as ${who}, with the connection gone when it saves, pages ${from + 1} to ${Math.min(from + PART, pressable.length)}`, async ({
      browser,
      baseURL,
    }) => {
      test.setTimeout(900_000);
      // Every save leaves its key, so an unchanged number means that nothing was saved.
      const before = sql("select count(*) from public.request_keys");
      const ctx = await contextAs(browser, baseURL!, who, {
        viewport: { width: 1280, height: 900 },
      });
      // Reads go through; everything that saves meets a dead line.
      await ctx.route("**/*", (route) => {
        const r = route.request();
        if (r.method() === "GET" || r.method() === "HEAD") return route.continue();
        const rpc = /\/rest\/v1\/rpc\/(\w+)/.exec(r.url());
        if (/\/auth\/v1\//.test(r.url()) || (rpc && !/^keyed_|_action$/.test(rpc[1]!)))
          return route.continue();
        return route.abort("internetdisconnected");
      });
      const page = await ctx.newPage();
      const seen = listen(page);
      const bad: string[] = [];
      const buttons = () =>
        page.locator("main button:visible:enabled, [role=dialog] button:visible:enabled");
      const mine = pressable.slice(from, from + PART);
      let pressed = 0;
      for (const path of mine) {
        await open(page, path);
        const home = page.url();
        const names: string[] = [];
        for (const b of await buttons().all())
          names.push(
            (
              await b.evaluate((e) => e.getAttribute("aria-label") ?? (e as HTMLElement).innerText)
            ).trim(),
          );
        // Many rows with the same button: the first two stand for all.
        const count = new Map<string, number>();
        for (const [i, name] of names.entries()) {
          const n = (count.get(name) ?? 0) + 1;
          count.set(name, n);
          if (n > 2) continue;
          seen.length = 0;
          const b = buttons().nth(i);
          await b.click({ timeout: 2_000 }).catch(() => {});
          pressed += 1;
          await page.waitForTimeout(120);
          const dialog = page.getByRole("dialog").last();
          if (await dialog.isVisible().catch(() => false)) {
            const last = dialog.locator("button:visible:enabled").last();
            await last.click({ timeout: 1_000 }).catch(() => {});
            await page.waitForTimeout(150);
          }
          const text = await page.locator("body").innerText();
          const word = NOT_WORDS.exec(text);
          if (word) bad.push(`${path} "${name}": shows "${word[0]}"`);
          if (
            /Something went wrong|This page couldn/i.test(text) &&
            !(await page.locator("main h1").count())
          )
            bad.push(`${path} "${name}": the page broke`);
          for (const s of new Set(seen)) bad.push(`${path} "${name}": ${s}`);
          // Start from a fresh page when the press left something behind.
          if (
            page.url() !== home ||
            (await page.getByRole("dialog").count()) ||
            (await buttons().count()) !== names.length
          )
            await open(page, path);
        }
      }
      await ctx.close();
      console.log(`${who}: ${pressed} buttons pressed on ${mine.length} pages`);
      expect([...new Set(bad)], [...new Set(bad)].join("\n")).toEqual([]);
      expect(sql("select count(*) from public.request_keys"), "nothing was saved").toBe(before);
    });
}
