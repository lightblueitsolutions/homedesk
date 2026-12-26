import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, sql } from "./helpers";
import { DEMO_TENANT, staffIds } from "../e2e/people";
import { untilLive } from "../e2e/live";

// The month-end statement (M6, DL-6020 to DL-6023): the page at three widths, a line and the report
// behind it, the file, who gets which part, and the Owner's switch, which is last because it is the
// whole company's.
test.describe.configure({ mode: "serial" });

const NORTH = "d1b00000-0000-4000-8000-000000000001";
const month = () => sql(`select to_char(app.tenant_today('${DEMO_TENANT}'), 'YYYY-MM')`);
const address = () => `/reports/month_statement?m=${month()}&b=${NORTH}`;

test.beforeAll(() => {
  // One payment of this month. Placed directly: the product writes the business day itself.
  sql(`begin; set local session_replication_role = replica;
    update public.tenant_settings set is_month_left_shown = true where tenant_id = '${DEMO_TENANT}';
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
    select '${DEMO_TENANT}', '${NORTH}', j.id, j.id, 'final', m.id, false, 1234.5, '${staffIds["demo.reception"]}', true, app.tenant_today('${DEMO_TENANT}'), gen_random_uuid(), '${staffIds["demo.reception"]}'
    from (select id from public.payment_modes where tenant_id = '${DEMO_TENANT}' and not is_cash_like and base_key = 'upi' limit 1) m,
         (select id from public.jobs where tenant_id = '${DEMO_TENANT}' and branch_id = '${NORTH}' order by id limit 1) j;
    commit;`);
});

for (const width of [360, 768, 1280]) {
  test(`the Owner reads one month of one location at ${width}px`, async ({ browser, baseURL }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.owner", {
      viewport: { width, height: 900 },
    });
    const page = await ctx.newPage();
    const errors: string[] = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await page.goto("/reports");
    await page.getByRole("link", { name: /Month-end statement/ }).click();
    await expect(page.getByRole("heading", { name: "Month-end statement" })).toBeVisible();
    await page.goto(address());
    for (const part of [
      "Billed",
      "Received",
      "Still owed now",
      "What is left before rent and salaries",
    ])
      await expect(page.getByRole("heading", { name: part, exact: true })).toBeVisible();
    await expect(page.getByText(/This is not profit/)).toBeVisible();
    await expectNoSidewaysScroll(page, width, "/reports/month_statement");

    // A line and the report it opens say the same amount.
    const line = page.getByRole("row", { name: /^Total received/ });
    const amount = (await line.getByRole("cell").textContent())!.trim();
    expect(amount).not.toBe("₹0.00");
    await line.getByRole("link").click();
    await expect(page.getByRole("heading", { name: "Collections", exact: true })).toBeVisible();
    await expect(page.locator("tfoot").getByText(amount, { exact: true }).first()).toBeVisible();
    expect(errors).toEqual([]);
    await ctx.close();
  });
}

test("the PDF, Excel and CSV are made; the CSV holds the lines of the page", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner");
  const page = await ctx.newPage();
  for (const [kind, start] of [
    ["PDF", "%PDF-"],
    ["Excel", "PK"],
    ["CSV", ""],
  ] as const) {
    await page.goto(address());
    const open = page.getByRole("button", { name: "Download", exact: true });
    await untilLive(open);
    await open.click();
    const got = page.waitForEvent("download", { timeout: 60_000 });
    await page.getByRole("button", { name: new RegExp(`^${kind}`) }).click();
    const file = await got;
    const body = await readFile(await file.path());
    expect(body.subarray(0, start.length).toString()).toBe(start);
    if (kind !== "CSV") continue;
    const text = body.toString("utf8");
    for (const words of ["Month-end statement", "Total of the bills", "Money in", "What is left"])
      expect(text).toContain(words);
  }
  await ctx.close();
});

test("a field person cannot open it", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.field1");
  const page = await ctx.newPage();
  await page.goto(address());
  await expect(page.getByRole("heading", { name: "Billed", exact: true })).toHaveCount(0);
  await ctx.close();
});

test("the Owner hides what is left, for everyone; others have no switch", async ({
  browser,
  baseURL,
}) => {
  const owner = await contextAs(browser, baseURL!, "demo.owner");
  const manager = await contextAs(browser, baseURL!, "demo.manager");
  const left = "What is left before rent and salaries";
  try {
    const page = await owner.newPage();
    await page.goto(address());
    const toggle = page.getByRole("switch", { name: /Show what is left/ });
    await untilLive(toggle);
    await toggle.click();
    await expect(page.getByRole("heading", { name: left })).toHaveCount(0);
    const other = await manager.newPage();
    await other.goto(address());
    await expect(other.getByRole("heading", { name: "Billed", exact: true })).toBeVisible();
    await expect(other.getByRole("heading", { name: left })).toHaveCount(0);
    await expect(other.getByRole("switch")).toHaveCount(0);
    await toggle.click();
    await expect(page.getByRole("heading", { name: left })).toBeVisible();
  } finally {
    sql(
      `update public.tenant_settings set is_month_left_shown = true where tenant_id = '${DEMO_TENANT}'`,
    );
    await owner.close();
    await manager.close();
  }
});
