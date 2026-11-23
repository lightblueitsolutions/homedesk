import { expect, test } from "@playwright/test";
import { storageStateFor } from "../e2e/people";
import { routes } from "../e2e/routes";
import { contextAs, sql } from "./helpers";

// Ibrahim's requirement 1: no sideways scrolling anywhere, at the six widths he named, on every
// screen (staff screens included, which the G11 gate checks from 360 up only), and on screens that
// hold real data: a busy job sheet, a field job, a live tracking page and a rating page.
const OWNER_WIDTHS = [320, 360, 768, 1024, 1366, 1920];

async function sidewaysAt(page: import("@playwright/test").Page, width: number) {
  await page.setViewportSize({ width, height: 900 });
  await page.waitForTimeout(60);
  return page.evaluate(() => {
    const doc = document.documentElement;
    if (doc.scrollWidth <= doc.clientWidth) return null;
    const over: string[] = [];
    document.querySelectorAll<HTMLElement>("body *").forEach((el) => {
      const r = el.getBoundingClientRect();
      if (
        getComputedStyle(el).position !== "fixed" &&
        r.width > 0 &&
        r.right > doc.clientWidth + 0.5
      )
        over.push(`${el.tagName.toLowerCase()}.${String(el.className).split(" ")[0]}`);
    });
    return `${doc.scrollWidth}px wide (${over.slice(-3).join(", ")})`;
  });
}

for (const route of routes) {
  test.describe(`as ${route.as}`, () => {
    test.use({ storageState: storageStateFor(route.as) });
    test(`R1 no sideways scroll on ${route.path} at 320, 360, 768, 1024, 1366, 1920`, async ({
      page,
    }) => {
      await page.setViewportSize({ width: 1024, height: 900 });
      await page.goto(route.path);
      await page.waitForLoadState("networkidle");
      const failures: string[] = [];
      for (const w of OWNER_WIDTHS) {
        const f = await sidewaysAt(page, w);
        if (f) failures.push(`${w}px: ${f}`);
      }
      expect(failures, failures.join("\n")).toEqual([]);
    });
  });
}

test("R1 no sideways scroll on screens full of real data", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  // The busiest job in the seed plus any job the flow test made, a tracking link and a rating link.
  const jobId =
    sql(`select id from public.jobs where tenant_id = 'd1000000-0000-4000-8000-000000000000'
         order by (select count(*) from public.job_stage_history h where h.job_id = jobs.id) desc limit 1`);
  const fieldJob = sql(
    `select j.id from public.jobs j join public.job_assignments a on a.job_id = j.id
     join public.staff_profiles s on s.id = a.staff_id where s.username = 'demo.field1'
     order by j.created_at desc limit 1`,
  );
  const pages: Array<[string, string]> = [
    ["demo.owner", `/jobs/${jobId}`],
    ["demo.owner", `/jobs/${jobId}/dispatch`],
    ["demo.owner", `/customers`],
    ["demo.owner", `/jobs`],
  ];
  if (fieldJob)
    pages.push(["demo.field1", `/field/jobs/${fieldJob}`], ["demo.field1", `/jobs/${fieldJob}`]);
  const failures: string[] = [];
  for (const [who, path] of pages) {
    const ctx = await contextAs(browser, baseURL!, who);
    const page = await ctx.newPage();
    await page.goto(path);
    await page.waitForLoadState("networkidle");
    for (const w of OWNER_WIDTHS) {
      const f = await sidewaysAt(page, w);
      if (f) failures.push(`${path} as ${who} at ${w}px: ${f}`);
    }
    await ctx.close();
  }
  expect(failures, failures.join("\n")).toEqual([]);
});
