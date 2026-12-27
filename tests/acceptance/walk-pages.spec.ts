import { expect, test } from "@playwright/test";
import { contextAs } from "./helpers";
import { NOT_WORDS, listen, open, paths } from "./walk";

// Final checks (M13): every page as every role at three widths. A page a role may not open has to say
// so in the product's own words; it never breaks.

// Nothing here changes a record, so the roles may go beside each other.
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
