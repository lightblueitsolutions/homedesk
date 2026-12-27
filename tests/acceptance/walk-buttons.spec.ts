import { expect, test } from "@playwright/test";
import { contextAs, sql } from "./helpers";
import { NOT_WORDS, listen, open, paths } from "./walk";

// Final checks (M13): every button of every page pressed once while nothing can be saved, as when the
// connection drops at that moment.

// Nothing here changes a record, so the parts may go beside each other. Nothing that saves may run at
// the same time: each part proves that not one save went through.
test.describe.configure({ mode: "parallel" });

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
