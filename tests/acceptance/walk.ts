import type { Page, Request } from "@playwright/test";
import { routes } from "../e2e/routes";

// What the two walks share: walk-pages.spec.ts opens every page as every role, walk-buttons.spec.ts
// presses every button (M13).

export const paths = [
  ...new Set(
    routes.filter((r) => r.as !== "nobody" && !/platform|support/.test(r.as)).map((r) => r.path),
  ),
];

/** What a person must never read: computer words, or a text key that has no text. */
export const NOT_WORDS =
  /\bundefined\b|\bNaN\b|\[object Object\]|\bInvalid Date\b|\b(?:jobs|money|field|reports|customers|settings|staff|common)\.[a-z]\w*\.[a-z]\w+/;

export function listen(page: Page): string[] {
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

/** What each page still waits for. */
const waiting = new WeakMap<Page, Set<Request>>();

/** Opens a page and waits until it is at rest. One that never is fails here and says why. */
export async function open(page: Page, path: string) {
  let asked = waiting.get(page);
  if (!asked) {
    const mine = (asked = new Set<Request>());
    waiting.set(page, mine);
    page.on("request", (r) => mine.add(r));
    page.on("requestfinished", (r) => mine.delete(r));
    page.on("requestfailed", (r) => mine.delete(r));
  }
  asked.clear();
  await page.goto(path);
  await page.waitForLoadState("networkidle", { timeout: 60_000 }).catch(() => {
    const left = [...asked].map((r) => `${r.method()} ${r.url().slice(0, 160)}`);
    throw new Error(`${path} does not come to rest, it waits for: ${left.join(", ") || "nothing"}`);
  });
}
