import { writeFileSync, mkdirSync } from "node:fs";
import { expect, test, type Browser, type Page } from "@playwright/test";
import { signIn } from "../e2e/people";

// Standard 8.1 section 25.7: measure how the key screens FEEL, on a throttled 4G connection and
// on a fast connection, so the numbers can be compared before and after the section 25 work.
// Runs only when HD_FEEL=1 (its own workflow, .github/workflows/perf-feel.yml), always against the
// throwaway local database of that run, never against a preview or the live site. It only opens
// pages and clicks menu links: it changes no data.
//
// Per screen it records (median of RUNS):
//   firstContentMs   time from starting the page to the first painted content (a skeleton counts)
//   cls              layout shift score while the page loads and settles
//   readyMs          time until the real content is on screen (no loading blocks left) = full load
//   navFirstMs       in-app click on the menu link -> first visible change (skeleton or page)
//   navReadyMs       in-app click -> the real content is on screen
//   tapMs            the click's own response time (browser Event Timing: input to next paint)

const RUNS = 3;
const NETWORKS = {
  fast: null,
  // Lighthouse's throttled mobile profile ("slow 4G"): 150 ms round trip, 1.6 Mbps down.
  "4g": {
    latency: 150,
    downloadThroughput: (1.6 * 1024 * 1024) / 8,
    uploadThroughput: (750 * 1024) / 8,
  },
} as const;

const SCREENS: { name: string; path: string; as: string; phone?: boolean }[] = [
  { name: "Home", path: "/", as: "demo.owner" },
  { name: "Orders board", path: "/jobs", as: "demo.manager" },
  { name: "Leads", path: "/leads", as: "demo.owner" },
  { name: "Customers", path: "/customers", as: "demo.owner" },
  { name: "Money statement", path: "/money/statement", as: "demo.manager" },
  { name: "Settings", path: "/settings", as: "demo.owner" },
  { name: "Field home (phone)", path: "/field", as: "demo.field1", phone: true },
];

/** Loading blocks, old style (before section 25) and new style. */
const LOADING =
  ".hd-loading, .hd-loading-shell, .hd-skel-area, .hd-skel-page, .hd-skel-list, [aria-busy='true'] .hd-skel";

const OBSERVE = `
  window.__feel = { cls: 0, events: [] };
  try {
    new PerformanceObserver((l) => { for (const e of l.getEntries()) if (!e.hadRecentInput) window.__feel.cls += e.value; })
      .observe({ type: "layout-shift", buffered: true });
    new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__feel.events.push({ name: e.name, duration: e.duration, start: e.startTime }); })
      .observe({ type: "event", buffered: true, durationThreshold: 16 });
  } catch (e) {}
  window.__diag = { text: NaN, textWhat: "", frames: 0 };
  (function loop() {
    window.__diag.frames++;
    if (Number.isNaN(window.__diag.text) && document.body) {
      const t = (document.body.innerText || "").trim();
      if (t.length) { window.__diag.text = performance.now(); window.__diag.textWhat = t.slice(0, 60); }
    }
    if (performance.now() < 15000) requestAnimationFrame(loop);
  })();
`;

const median = (xs: number[]) => {
  const s = xs.filter((x) => Number.isFinite(x)).sort((a, b) => a - b);
  return s.length ? Math.round(s[Math.floor(s.length / 2)]!) : NaN;
};

async function contextFor(
  browser: Browser,
  baseURL: string,
  who: string,
  phone: boolean,
  net: keyof typeof NETWORKS,
) {
  const jar = await signIn(baseURL, who);
  const storageState = await jar.storageState();
  await jar.dispose();
  const ctx = await browser.newContext({
    baseURL,
    storageState,
    viewport: phone ? { width: 390, height: 844 } : { width: 1440, height: 900 },
    isMobile: phone,
    hasTouch: phone,
  });
  await ctx.addInitScript(OBSERVE);
  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  const n = NETWORKS[net];
  await cdp.send("Network.enable");
  await cdp.send("Network.setCacheDisabled", { cacheDisabled: false });
  if (n) await cdp.send("Network.emulateNetworkConditions", { offline: false, ...n });
  return { ctx, page };
}

async function waitReady(page: Page, path: string, t0: number, timeout = 30_000) {
  // Content ready: on the right address, the page has a heading or main content, and no loading blocks.
  return page.evaluate(
    ({ path, LOADING, t0, timeout }) =>
      new Promise<{ first: number; ready: number }>((resolve) => {
        let first = NaN;
        const end = t0 + timeout;
        const tick = () => {
          const now = performance.now();
          const here = location.pathname === path;
          const loading = document.querySelector(LOADING);
          const main = document.querySelector("main, [role=main], .app-main, body");
          // Only what the browser has painted counts: nothing is painted before the first paint.
          const fcp = performance.getEntriesByName("first-contentful-paint")[0]?.startTime;
          const painted = fcp !== undefined;
          const at = Math.max(now, painted ? fcp : now) - t0;
          const visible =
            painted && (Boolean(loading) || (here && (main?.textContent ?? "").trim().length > 0));
          if (visible && Number.isNaN(first)) first = at;
          if (painted && here && !loading && (main?.textContent ?? "").trim().length > 0)
            return resolve({ first, ready: at });
          if (now > end) return resolve({ first, ready: NaN });
          requestAnimationFrame(tick);
        };
        tick();
      }),
    { path, LOADING, t0, timeout },
  );
}

test.describe.configure({ mode: "serial" });

const results: Record<string, unknown>[] = [];

for (const net of Object.keys(NETWORKS) as (keyof typeof NETWORKS)[]) {
  for (const s of SCREENS) {
    test(`${s.name} on ${net}`, async ({ browser, baseURL }) => {
      test.setTimeout(240_000);
      const first: number[] = [];
      const cls: number[] = [];
      const ready: number[] = [];
      const navFirst: number[] = [];
      const navReady: number[] = [];
      const tap: number[] = [];
      for (let r = 0; r < RUNS; r++) {
        const { ctx, page } = await contextFor(browser, baseURL!, s.as, Boolean(s.phone), net);
        // Full page load.
        await page.goto(s.path, { waitUntil: "commit" });
        const t = await waitReady(page, s.path, 0);
        await page.waitForTimeout(1500);
        const paint = await page.evaluate(() => {
          const fcp = performance.getEntriesByName("first-contentful-paint")[0];
          return {
            fcp: fcp ? fcp.startTime : NaN,
            cls: (window as unknown as { __feel: { cls: number } }).__feel.cls,
          };
        });
        const diag = await page.evaluate(() => {
          const w = window as unknown as { $RT?: number; __diag: { text: number; textWhat: string } };
          const nav = performance.getEntriesByType("navigation")[0] as PerformanceNavigationTiming;
          const css = performance
            .getEntriesByType("resource")
            .filter((e) => e.name.endsWith(".css"))
            .map((e) => Math.round((e as PerformanceResourceTiming).responseEnd));
          return {
            respStart: Math.round(nav.responseStart),
            respEnd: Math.round(nav.responseEnd),
            domInteractive: Math.round(nav.domInteractive),
            cssCount: css.length,
            cssLast: css.length ? Math.max(...css) : NaN,
            rt: w.$RT === undefined ? null : Math.round(w.$RT),
            text: Math.round(w.__diag.text),
            textWhat: w.__diag.textWhat,
          };
        });
        console.log(`DIAG ${JSON.stringify({ screen: s.name, net, run: r, fcp: Math.round(paint.fcp), ready: Math.round(t.ready), ...diag })}`);
        first.push(paint.fcp);
        cls.push(paint.cls);
        ready.push(t.ready);

        // In-app move from another screen to this one.
        const startPath = s.phone ? "/field/earnings" : s.path === "/" ? "/customers" : "/";
        await page.goto(startPath, { waitUntil: "load" });
        await waitReady(page, startPath, 0);
        await page.waitForTimeout(1000);
        // The same in-app move a menu link makes (Next.js router push), started by a real tap on a
        // button we add, so it is the same for every screen and every version.
        await page.evaluate((path) => {
          const b = document.createElement("button");
          b.id = "feel-go";
          b.textContent = "go";
          b.style.cssText =
            "position:fixed;right:8px;bottom:8px;z-index:99999;width:60px;height:40px";
          b.addEventListener("click", () => {
            (
              window as unknown as { next: { router: { push: (p: string) => void } } }
            ).next.router.push(path);
          });
          document.body.appendChild(b);
          (window as unknown as { __feel: { events: unknown[] } }).__feel.events = [];
        }, s.path);
        const box = await page.locator("#feel-go").boundingBox();
        const t0 = await page.evaluate(() => performance.now());
        await page.mouse.click(box!.x + 30, box!.y + 20);
        const n = await waitReady(page, s.path, t0);
        navFirst.push(n.first);
        navReady.push(n.ready);
        await page.waitForTimeout(500);
        const ev = await page.evaluate(() =>
          (
            window as unknown as { __feel: { events: { name: string; duration: number }[] } }
          ).__feel.events.filter((e) =>
            ["pointerdown", "pointerup", "click", "mousedown", "mouseup"].includes(e.name),
          ),
        );
        // Under 16 ms the browser does not report the event: the response came within one frame.
        tap.push(ev.length ? Math.max(...ev.map((e) => e.duration)) : 16);
        await ctx.close();
      }
      const row = {
        screen: s.name,
        network: net,
        firstContentMs: median(first),
        cls: Number((cls.sort((a, b) => a - b)[Math.floor(cls.length / 2)] ?? NaN).toFixed(3)),
        readyMs: median(ready),
        navFirstMs: median(navFirst),
        navReadyMs: median(navReady),
        tapMs: median(tap),
      };
      results.push(row);
      console.log(`FEEL ${JSON.stringify(row)}`);
      expect(Number.isFinite(row.readyMs)).toBe(true);
    });
  }
}

test.afterAll(() => {
  mkdirSync("test-results", { recursive: true });
  writeFileSync("test-results/perf-feel.json", JSON.stringify(results, null, 2));
});
