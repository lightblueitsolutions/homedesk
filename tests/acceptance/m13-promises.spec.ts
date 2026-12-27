import { readFileSync } from "node:fs";
import { expect, test } from "@playwright/test";
import {
  W,
  contextAs,
  expectNoSidewaysScroll,
  fillAddress,
  firstEntry,
  freshMobile,
  phone,
  sql,
} from "./helpers";
import { DEMO_TENANT } from "../e2e/people";
import { untilLive } from "../e2e/live";
import { makeZip } from "../../src/core/files/test-zip";

// Promises about screens that worked but had no test of their own (M13, docs/feature-ledger.md).
// Each test names the row it proves. The ones about the database are in
// supabase/tests/database/99_m13_promises.test.sql.
test.use({ actionTimeout: 15_000 });

const desk = { viewport: { width: 1280, height: 900 } };
const id = (q: string) => sql(q).split("\n")[0]!;

test("P1A-064: a new link for a person can be copied or sent on WhatsApp", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  const staff = id(
    `select id from public.staff_profiles where tenant_id = '${DEMO_TENANT}' and username = 'demo.cashier'`,
  );
  await page.goto(`/staff/${staff}`);
  const issue = page.getByRole("button", { name: /^Create .*link$/ });
  await untilLive(issue);
  await issue.click();
  const whatsApp = page.getByRole("link", { name: "Send by WhatsApp" });
  await expect(whatsApp).toBeVisible();
  const href = decodeURIComponent((await whatsApp.getAttribute("href"))!);
  expect(href).toMatch(/^https:\/\/wa\.me\/\d{10,15}\?text=/);
  expect(href).toMatch(/\/link\/[A-Za-z0-9_-]{40,}/);
  await expect(page.getByRole("button", { name: "Copy link" })).toBeVisible();
  await ctx.close();
});

test("P1A-150, C2-006, C1-036: the new entry is in numbered steps, with help for the map link", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  const steps = (await page.locator(".jobs-step").allTextContents()).map(Number);
  expect(steps.length).toBeGreaterThan(2);
  expect(steps).toEqual(steps.map((_, i) => i + 1));
  await page.getByRole("button", { name: "Google Maps link", exact: true }).click();
  await expect(page.getByRole("button", { name: /paste/i }).first()).toBeVisible();
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "new entry");
  await page.setViewportSize(desk.viewport);
  const customer = id(
    `select id from public.customers where tenant_id = '${DEMO_TENANT}' and status = 'active' order by created_at limit 1`,
  );
  await page.goto(`/customers/${customer}`);
  const tab = page.getByRole("tab", { name: /^Addresses/ });
  await untilLive(tab);
  await page.addLocatorHandler(page.getByRole("button", { name: "Dismiss" }).first(), (dismiss) =>
    dismiss.click(),
  );
  await tab.click();
  await page.getByRole("button", { name: "Add address" }).click();
  await expect(
    page.getByText(/to send their current location on WhatsApp\. Live location cannot be copied/),
  ).toBeVisible();
  await ctx.close();
});

test("P1A-185: a quick entry is saved within 10 seconds", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  await page.goto("/customers");
  const quick = page
    .locator(".app-topbar")
    .getByRole("button", { name: "Repeat order (Pharmacy delivery)" });
  await untilLive(quick);
  const mobile = freshMobile();
  const started = Date.now();
  await quick.click();
  const box = page.getByRole("dialog");
  await box.getByRole("textbox", { name: /Mobile/ }).fill(mobile);
  await box.getByRole("button", { name: "Add", exact: true }).click();
  await expect(page.getByText(/^PD-\d+ added\.$/).first()).toBeVisible();
  expect(Date.now() - started).toBeLessThan(10_000);
  expect(
    Number(
      id(
        `select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile like '%${mobile}'`,
      ),
    ),
  ).toBe(1);
  await ctx.close();
});

test("P1A-204: a second workspace shows a warning whose Continue waits 5 seconds", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  const mobile = freshMobile();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  await page.getByRole("switch", { name: "Lab sample collection" }).click();
  await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(mobile);
  await page.getByRole("textbox", { name: "Name", exact: true }).fill("Two Workspaces");
  await fillAddress(page, "4 Trip Street");
  await page.getByRole("button", { name: "Typed address only" }).click();
  for (const need of await page.getByRole("textbox", { name: /What is needed/ }).all())
    await need.fill("Both");
  await page.getByRole("button", { name: "Save entry" }).click();
  const box = page.getByRole("dialog", { name: "This makes one trip" });
  await expect(box).toBeVisible();
  const shown = Date.now();
  await expect(box.getByRole("button", { name: /^Continue \(\d\)$/ })).toBeDisabled();
  const go = box.getByRole("button", { name: "Continue", exact: true });
  await expect(go).toBeEnabled({ timeout: 8_000 });
  expect(Date.now() - shown).toBeGreaterThan(3_500);
  await go.click();
  await expect(box).toHaveCount(0);
  await expect
    .poll(() =>
      id(
        `select count(*) || '/' || count(distinct j.trip_id) from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile like '%${mobile}'`,
      ),
    )
    .toBe("2/1");
  await ctx.close();
});

test("P1A-193, P1B-015, P1B-018: the order page leads to the map, the customer and dispatch, which starts on Own bike and takes a team", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  const order = await firstEntry(page, W.pharmacy, {
    mobile: freshMobile(),
    name: "Page Links",
    needs: "One box",
  });
  await expect(page.getByText("12 Acceptance Street").first()).toBeVisible();
  await expect(page.locator('a[href^="/customers/"]').first()).toBeVisible();
  const link = "https://www.google.com/maps?q=9.93,76.26";
  sql(
    `set session_replication_role = replica; update public.jobs set is_pending_lead = false, stage_id = (select s.id from public.workspace_stages s where s.workspace_id = '${W.pharmacy}' and s.tag = 'new'), location_kind = 'map_link', location_link = '${link}' where id = '${order.id}'`,
  );
  await page.reload();
  await expect(page.getByRole("link", { name: "Open map" })).toHaveAttribute("href", link);
  await page.goto(`/jobs/${order.id}/dispatch`);
  const transport = page.getByRole("combobox", { name: /^Transport/ });
  await expect(transport).toBeVisible();
  await expect(transport.locator("option:checked")).toHaveText(/Own bike/);
  await expect(page.getByText("Accompanying staff")).toBeVisible();
  await expect(
    page.getByText(/km in a straight line from the|Unknown \(no map position/),
  ).toBeVisible();
  await ctx.close();
});

test("P1B-040: the phone stays awake while an order is in progress", async ({
  browser,
  baseURL,
}) => {
  // Any open order, handed to this driver and begun for the length of the test.
  const job = id(`select j.id from public.jobs j
    where j.tenant_id = '${DEMO_TENANT}' and j.workspace_id = '${W.pharmacy}' and not j.is_pending_lead
      and j.completed_at is null and j.cancelled_at is null order by j.created_at, j.id limit 1`);
  const [stage, driver] = sql(
    `select stage_id, coalesce(quote_literal(driver_staff_id::text), 'null') from public.jobs where id = '${job}'`,
  ).split("|");
  sql(`set session_replication_role = replica;
    update public.jobs j set
      driver_staff_id = (select id from public.staff_profiles where username = 'demo.field1'),
      stage_id = (select w.id from public.workspace_stages w where w.workspace_id = j.workspace_id and w.tag = 'in_progress' order by w.sort_order limit 1)
    where j.id = '${job}'`);
  const ctx = await contextAs(browser, baseURL!, "demo.field1", phone);
  await ctx.addInitScript(() => {
    const asked: string[] = [];
    Object.assign(window, { asked });
    Object.defineProperty(navigator, "wakeLock", {
      configurable: true,
      value: {
        request: async (kind: string) => {
          asked.push(kind);
          return { release: async () => undefined };
        },
      },
    });
  });
  const page = await ctx.newPage();
  await page.goto(`/field/jobs/${job}`);
  await expect
    .poll(() => page.evaluate(() => (window as unknown as { asked: string[] }).asked))
    .toContain("screen");
  await ctx.close();
  sql(
    `set session_replication_role = replica; update public.jobs set stage_id = '${stage}', driver_staff_id = ${driver} where id = '${job}'`,
  );
});

test("P1B-150: an iPhone is told to add HomeDesk to the home screen first", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.field1", {
    ...phone,
    userAgent:
      "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
  });
  const page = await ctx.newPage();
  await page.goto("/me");
  await expect(page.getByText(/tap Share, then Add to Home Screen/)).toBeVisible();
  await ctx.close();
});

test("P1B-143, P3-123: a customer rates, reads Thank you, and a low rating offers a complaint", async ({
  browser,
  baseURL,
}) => {
  const token = `r${Date.now()}`.padEnd(43, "M");
  const maker = await contextAs(browser, baseURL!, "demo.reception", desk);
  const { id: job } = await firstEntry(await maker.newPage(), W.pharmacy, {
    mobile: freshMobile(),
    name: "Rating Person",
    needs: "One box",
  });
  await maker.close();
  // How an order is completed has tests of its own; here it only has to be completed.
  sql(`begin; set local session_replication_role = replica;
    update public.jobs j set completed_at = now(), stage_id = s.id, is_pending_lead = false from public.workspace_stages s
      where j.id = '${job}' and s.workspace_id = j.workspace_id and s.tag = 'completed';
    commit;
    insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at)
    select j.tenant_id, j.id, j.branch_id, extensions.digest('${token}', 'sha256'), now() + interval '1 day'
    from public.jobs j where j.id = '${job}'`);
  const visitor = await browser.newContext({ baseURL: baseURL!, ...phone });
  const page = await visitor.newPage();
  await page.goto(`/r/${token}`);
  const stars = page.getByRole("button", { name: /1/ }).filter({ hasText: "★" });
  await untilLive(stars.first());
  for (const star of await stars.all()) await star.click();
  await page.getByRole("button", { name: "Send rating" }).click();
  await expect(page.getByRole("heading", { name: "Thank you" })).toBeVisible();
  await visitor.close();
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const office = await ctx.newPage();
  await office.goto("/ratings");
  await expect(office.getByRole("link", { name: /complaint/i }).first()).toBeVisible();
  await ctx.close();
});

test("P1B-165: the audit trail can be filtered to one record and by action", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  const [action, record] = id(
    `select action || '|' || record_id from public.activity_log where tenant_id = '${DEMO_TENANT}' and record_id is not null order by created_at desc limit 1`,
  ).split("|");
  await page.goto("/activity");
  await untilLive(page.locator("#f-action"));
  await expect(page.locator("#f-type")).toBeVisible();
  await page.goto(`/activity?record=${record}&action=${action}`);
  const other = Number(
    id(
      `select count(*) from public.activity_log where tenant_id = '${DEMO_TENANT}' and record_id = '${record}' and action = '${action}'`,
    ),
  );
  await expect(page.locator(".adm-log__row")).toHaveCount(Math.min(other, 50));
  await expect(page.locator(".adm-log__row").first()).toBeVisible();
  await ctx.close();
});

test("P1B-206, C2-012, C2-013: HomeDesk can be added to a home screen, with its own mark", async ({
  request,
}) => {
  const manifest = await (await request.get("/manifest.webmanifest")).json();
  expect(manifest).toMatchObject({ name: "HomeDesk", display: "standalone", start_url: "/" });
  for (const icon of manifest.icons as { src: string; type: string }[]) {
    const res = await request.get(icon.src);
    expect(res.status(), icon.src).toBe(200);
    expect(res.headers()["content-type"]).toContain(icon.type);
  }
  const page = await (await request.get("/sign-in")).text();
  for (const rel of ["icon", "apple-touch-icon", "manifest"])
    expect(page).toMatch(new RegExp(`<link rel="${rel}"`));
});

test("P2-012, P2-013: leads come from an Excel file, and the rows left out can be downloaded", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/leads/import");
  const file = page.locator('input[type="file"]');
  await untilLive(file);
  const good = freshMobile();
  const cells = [
    ["Name", "Mobile"],
    ["Import One", good],
    ["Import Two", "12"],
  ];
  const data = cells
    .map(
      (row) => `<row>${row.map((c) => `<c t="inlineStr"><is><t>${c}</t></is></c>`).join("")}</row>`,
    )
    .join("");
  await file.setInputFiles({
    name: "camp.xlsx",
    mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    buffer: Buffer.from(
      makeZip({
        "xl/workbook.xml": "<workbook/>",
        "xl/worksheets/sheet1.xml": `<worksheet><sheetData>${data}</sheetData></worksheet>`,
      }),
    ),
  });
  await page.getByRole("combobox", { name: /Source/ }).selectOption({ index: 1 });
  const callers = page.getByRole("switch");
  if ((await callers.first().getAttribute("aria-checked")) !== "true")
    await callers.first().click();
  await page.getByRole("button", { name: "Import 1 lead" }).click();
  await expect(page.getByText("Import finished")).toBeVisible();
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Download rows not imported" }).click();
  const got = await download;
  expect(got.suggestedFilename()).toBe("camp-not-imported.csv");
  const text = readFileSync(await got.path(), "utf8");
  expect(text).toContain("Import Two");
  expect(text).not.toContain("Import One");
  expect(id(`select name from public.leads where mobile like '%${good}'`)).toBe("Import One");
  await ctx.close();
});
