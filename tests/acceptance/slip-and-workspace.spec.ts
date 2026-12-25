import { expect, test } from "@playwright/test";
import { W, contextAs, sql } from "./helpers";

const WIDTHS = [360, 768, 1280];
const TENANT = "d1000000-0000-4000-8000-000000000000";

const noSideways = async (page: import("@playwright/test").Page) => {
  for (const width of WIDTHS) {
    await page.setViewportSize({ width, height: 800 });
    const over = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(over, `sideways at ${width}`).toBeLessThanOrEqual(0);
  }
};

test("the delivery slip sends the driver to the address's corrected point", async ({
  browser,
  baseURL,
}) => {
  const [job, address] = sql(
    `select j.id, j.address_id from public.jobs j join public.customer_addresses a on a.id = j.address_id
     where j.workspace_id = '${W.pharmacy}' and not j.is_pending_lead and a.erased_at is null order by j.job_number limit 1`,
  ).split("|") as [string, string];
  const link = sql(
    `select coalesce(quote_literal(map_link), 'null') from public.customer_addresses where id = '${address}'`,
  );
  // The database works the point out from the saved map link.
  const setLink = (value: string) =>
    sql(`update public.customer_addresses set map_link = ${value} where id = '${address}'`);
  const context = await contextAs(browser, baseURL!, "demo.owner");
  try {
    setLink("'https://maps.google.com/?q=9.812345,76.154321'");
    const page = await context.newPage();
    await page.goto(`/jobs/${job}/slip`);
    const code = page.getByRole("img", { name: "Scan for directions" });
    await expect(code).toBeVisible();
    const before = await code.innerHTML();
    // The point is corrected: the printed code leads to the new place.
    setLink("'https://maps.google.com/?q=9.912345,76.254321'");
    await page.reload();
    await expect(code).toBeVisible();
    expect(await code.innerHTML()).not.toBe(before);
    await expect(page.getByRole("article")).not.toContainText("jobs.slip");
    await noSideways(page);
  } finally {
    setLink(link);
    await context.close();
  }
});

test("Settings > Workspaces says which workspace is on nowhere", async ({ browser, baseURL }) => {
  const name = `Nowhere ${Date.now() % 100000}`;
  const context = await contextAs(browser, baseURL!, "demo.owner");
  sql(
    `insert into public.workspaces (tenant_id, display_name, workspace_type, job_number_prefix, sort_order)
     values ('${TENANT}', '${name}', 'service', 'Z' || chr(65 + (random() * 25)::int) || chr(65 + (random() * 25)::int), 90)`,
  );
  try {
    const page = await context.newPage();
    await page.goto("/settings/workspaces");
    await expect(page.getByText("Not switched on at any")).toContainText(name);
    await noSideways(page);
    // Nor inside the table: the last switch of a row is in view at every width.
    const table = page.locator(".settings-table .hd-table-wrap");
    for (const width of WIDTHS) {
      await page.setViewportSize({ width, height: 800 });
      expect(await table.evaluate((n) => n.scrollWidth - n.clientWidth)).toBeLessThanOrEqual(0);
      const last = page.getByRole("switch", { name: `${name}: Active` });
      const box = (await last.boundingBox())!;
      const card = (await table.boundingBox())!;
      expect(box.x + box.width).toBeLessThanOrEqual(card.x + card.width);
    }
  } finally {
    sql(`update public.workspaces set is_active = false where display_name = '${name}'`);
    await context.close();
  }
});
