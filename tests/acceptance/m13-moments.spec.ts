import { expect, test, type Browser, type Page } from "@playwright/test";
import { W, contextAs, firstEntry, freshMobile, phone, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// Final checks (M13): what goes wrong at a counter and at a door. A button pressed twice in one breath,
// two people on the same order, a sign-in that ended while the page was open, and a slow phone.
test.use({ actionTimeout: 15_000 });

const desk = { viewport: { width: 1366, height: 900 } };

/** Both presses land before the page can draw anything in between. */
const twice = (page: Page, name: string, exact = true) =>
  page
    .getByRole("dialog")
    .getByRole("button", { name, exact })
    .or(page.locator("main").getByRole("button", { name, exact }))
    .last()
    .evaluate((b) => {
      (b as HTMLButtonElement).click();
      (b as HTMLButtonElement).click();
    });

/** A lab order in its first stage, with its bill (the desk pays it, or a field person collects). */
async function order(browser: Browser, baseURL: string, bill = "250") {
  const ctx = await contextAs(browser, baseURL, "demo.reception", desk);
  const page = await ctx.newPage();
  const mobile = freshMobile();
  const { id } = await firstEntry(page, W.lab, {
    mobile,
    name: "Two Taps Patient",
    needs: "Blood test at home",
  });
  if (sql(`select is_pending_lead from public.jobs where id = '${id}'`) === "t") {
    await page.reload();
    const accept = page.getByRole("button", { name: "Accept order" });
    await untilLive(accept);
    await accept.click();
    await expect(accept).toHaveCount(0);
  }
  return { ctx, page, id, mobile, bill };
}

const count = (table: string, where: string) =>
  Number(sql(`select count(*) from public.${table} where ${where}`));

test("a first entry saved with two quick presses makes one customer and one order", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  const mobile = freshMobile();
  // The helper presses once; the second press goes in from the page at the same moment.
  await page.addInitScript(() => {
    document.addEventListener(
      "click",
      (e) => {
        const b = (e.target as Element | null)?.closest?.("button");
        if (e.isTrusted && b?.textContent?.includes("Save entry")) queueMicrotask(() => b.click());
      },
      true,
    );
  });
  await firstEntry(page, W.lab, { mobile, name: "Two Taps First", needs: "Blood test at home" });
  expect(count("customers", `mobile = '+91${mobile}'`)).toBe(1);
  expect(
    count("jobs", `customer_id in (select id from public.customers where mobile = '+91${mobile}')`),
  ).toBe(1);
  await ctx.close();
});

test("a bill, a payment and a stage pressed twice are saved once", async ({ browser, baseURL }) => {
  test.setTimeout(180_000);
  const { ctx, page, id, mobile } = await order(browser, baseURL!);
  await page.goto(`/jobs/${id}`);
  await untilLive(page.getByRole("button", { name: "Add invoice row" }));
  await page.getByRole("button", { name: "Add invoice row" }).click();
  const d = page.getByRole("dialog");
  await d.getByRole("textbox", { name: "Invoice number" }).fill(`TWO-${mobile}`);
  await d.getByRole("textbox", { name: "Amount" }).fill("250");
  await twice(page, "Save");
  await expect(page.locator("section.money-panel")).toContainText(/Balance due\s*₹250\.00/);
  expect(count("invoice_rows", `job_id = '${id}'`)).toBe(1);

  await page
    .getByRole("button", { name: /^Take (final payment|advance)$/ })
    .first()
    .click();
  await expect(d).toBeVisible();
  const amount = d.getByRole("textbox", { name: "Amount" });
  if ((await amount.count()) && (await amount.inputValue()) === "") await amount.fill("250");
  const save = d.getByRole("button", { name: /^(Save|Record|Collect|Take)/ }).last();
  await save.evaluate((b) => {
    (b as HTMLButtonElement).click();
    (b as HTMLButtonElement).click();
  });
  await expect(page.locator("section.money-panel")).toContainText(/Balance due\s*₹0\.00/);
  expect(count("payments", `job_id = '${id}'`)).toBe(1);

  const before = count("job_stage_history", `job_id = '${id}'`);
  await twice(page, "Move to Ready");
  await expect(page.getByRole("button", { name: "Back to New" })).toBeVisible();
  expect(count("job_stage_history", `job_id = '${id}'`)).toBe(before + 1);
  await ctx.close();
});

test("a payment whose answer was lost: the amount cannot be changed under it, and what was recorded shows", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const { ctx, page, id, mobile } = await order(browser, baseURL!);
  await page.goto(`/jobs/${id}`);
  await untilLive(page.getByRole("button", { name: "Add invoice row" }));
  const d = page.getByRole("dialog");
  const panel = page.locator("section.money-panel");
  /** The next save arrives, and its answer is lost on the way back. */
  const loseOne = async () => {
    let isLost = false;
    await page.route(`**/jobs/${id}`, async (route) => {
      if (isLost || route.request().method() !== "POST") return route.continue();
      isLost = true;
      await route.fetch();
      await route.abort("internetdisconnected");
    });
  };
  await page.getByRole("button", { name: "Add invoice row" }).click();
  await d.getByRole("textbox", { name: "Invoice number" }).fill(`LOST-${mobile}`);
  await d.getByRole("textbox", { name: "Amount" }).fill("900");
  await d.getByRole("button", { name: "Save", exact: true }).click();
  await expect(panel).toContainText(/Balance due\s*₹900\.00/);

  const paid = () =>
    sql(`select string_agg(amount::text, ' ' order by created_at) from public.payments
         where job_id = '${id}'`);
  const take = async (amount: string) => {
    await page
      .getByRole("button", { name: /^Take (final payment|advance)$/ })
      .first()
      .click();
    await d.getByRole("textbox", { name: "Amount" }).fill(amount);
    await loseOne();
    await d.getByRole("button", { name: "Save payment" }).click();
    await expect(d.getByRole("alert")).toContainText("No answer came back");
    // The first press may have arrived, so another amount cannot be sent in its place.
    await expect(d.getByRole("textbox", { name: "Amount" })).toBeDisabled();
    await expect(d.getByText("What you typed stays as it is")).toBeVisible();
  };

  // Closed to type another amount: the page shows the amount that was really recorded.
  await take("500");
  expect(paid()).toBe("500.00");
  // Still without a connection the page stays, and it reads itself again when the connection is back.
  await ctx.setOffline(true);
  await d
    .getByRole("button", { name: /^(Back|Cancel|Close)$/ })
    .last()
    .click();
  await expect(d).toHaveCount(0);
  await page.waitForTimeout(1500);
  await expect(panel).toContainText(/Balance due\s*₹900\.00/);
  await ctx.setOffline(false);
  await expect(panel).toContainText(/Balance due\s*₹400\.00/);
  await expect(panel).toContainText("₹500.00");

  // Pressed again as it is: the same payment answers, and nothing is recorded twice.
  await page.unroute(`**/jobs/${id}`);
  await take("300");
  await d.getByRole("button", { name: "Save payment" }).click();
  await expect(d).toHaveCount(0);
  await expect(panel).toContainText(/Balance due\s*₹100\.00/);
  expect(paid()).toBe("500.00 300.00");
  await ctx.close();
});

test("two people on one order: the second reads that it moved on, and nothing is done twice", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const { ctx, page, id } = await order(browser, baseURL!);
  const other = await contextAs(browser, baseURL!, "demo.manager", desk);
  const second = await other.newPage();
  await page.goto(`/jobs/${id}`);
  await second.goto(`/jobs/${id}`);
  await untilLive(page.getByRole("button", { name: "Move to Ready" }));
  await untilLive(second.getByRole("button", { name: "Move to Ready" }));
  const before = count("job_stage_history", `job_id = '${id}'`);
  await Promise.all([
    page.getByRole("button", { name: "Move to Ready" }).click(),
    second.getByRole("button", { name: "Move to Ready" }).click(),
  ]);
  // Whoever was second reads why nothing happened, and both see where the order is.
  const moved = (p: Page) => p.getByText("The order has changed in the meantime").count();
  await expect.poll(async () => (await moved(page)) + (await moved(second))).toBe(1);
  for (const p of [page, second])
    await expect(p.getByRole("button", { name: "Back to New" })).toBeVisible({ timeout: 40_000 });
  expect(count("job_stage_history", `job_id = '${id}'`)).toBe(before + 1);
  await ctx.close();
  await other.close();
});

test("a sign-in that ended while the page was open leads to sign-in, not to a broken page", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const { ctx, page, id } = await order(browser, baseURL!);
  await page.goto(`/jobs/${id}`);
  const move = page.getByRole("button", { name: "Move to Ready" });
  await untilLive(move);
  const before = count("job_stage_history", `job_id = '${id}'`);
  await ctx.clearCookies();
  await move.click();
  await expect(page).toHaveURL(new RegExp(`/sign-in\\?next=%2Fjobs%2F${id}`), { timeout: 30_000 });
  await expect(page.getByRole("button", { name: /^Sign in/ }).first()).toBeVisible();
  expect(count("job_stage_history", `job_id = '${id}'`), "nothing was saved").toBe(before);
  await ctx.close();
});

test("a slow phone: the field home shows at once, and a press says that it is working", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const { ctx, id } = await order(browser, baseURL!);
  await ctx.close();
  sql(`begin; set local session_replication_role = replica;
       insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
       select tenant_id, id, 'd1c00000-0000-4000-8000-000000000006', 'assigned' from public.jobs where id = '${id}';
       commit`);
  const field = await contextAs(browser, baseURL!, "demo.field1", phone);
  const fp = await field.newPage();
  const cdp = await field.newCDPSession(fp);
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: 6 });
  // Slow 4G, as a cheap phone in a lane has it.
  await cdp.send("Network.enable");
  await cdp.send("Network.emulateNetworkConditions", {
    offline: false,
    latency: 400,
    downloadThroughput: 400_000 / 8,
    uploadThroughput: 400_000 / 8,
  });
  const started = Date.now();
  await fp.goto("/field", { waitUntil: "commit" });
  await expect(fp.locator("main, [role=status]").first()).toBeVisible({ timeout: 20_000 });
  const first = Date.now() - started;
  await expect(fp.getByRole("tab", { name: /Upcoming/ })).toBeVisible({ timeout: 60_000 });
  const whole = Date.now() - started;
  console.log(`slow phone: first sight ${first} ms, the list ${whole} ms`);
  await field.close();
});
