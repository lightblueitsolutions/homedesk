import { expect, test, type Page } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, sql, W } from "./helpers";
import { untilLive } from "../e2e/live";
import { DEMO_TENANT, staffIds } from "../e2e/people";

// Recurring orders (M7, DL-6100 to DL-6114), the way the front desk uses them: a plan is made on the
// customer page, the customer says yes, HomeDesk makes the order, dates are skipped and moved, the
// plan is paused and resumed, and a finished order becomes a plan of a customer who then says no.
test.describe.configure({ mode: "serial" });

const NORTH = "d1b00000-0000-4000-8000-000000000001";
const CUSTOMER = "d1d00000-0000-4000-8000-000000000002";
const FINISHED = "d1e0a700-0000-4000-8000-000000000007";
const NEED = "Browser test: ten boxes of the usual";
const tag = `${Date.now()}`.slice(-6);
const need = `${NEED} ${tag}`;
const second = `Browser test: once more ${tag}`;
const WIDTHS = [360, 768, 1280];

let plan = "";
let order = "";

/** A day the location is open, at least this many days from today, by the company's own clock. */
const openDay = (from: number) =>
  sql(`select d::date::text from generate_series(app.tenant_today('${DEMO_TENANT}') + ${from}, app.tenant_today('${DEMO_TENANT}') + ${from + 30}, interval '1 day') d
       where app.branch_is_open_on('${NORTH}', d::date) order by d limit 1`);
const planRow = (what: string) =>
  sql(`select ${what} from public.recurring_plans where id = '${plan}'`);

async function everyWidth(page: Page, label: string) {
  for (const width of WIDTHS) await expectNoSidewaysScroll(page, width, `${label} at ${width}`);
}

function watchErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(e.message));
  return errors;
}

test.beforeAll(() => {
  // A finished order to repeat. Placed directly: finishing one is tested elsewhere.
  sql(`begin; set local session_replication_role = replica;
    insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by, created_at, completed_at, completed_by)
    select '${FINISHED}', '${DEMO_TENANT}', '${NORTH}', '${W.pharmacy}', 'PD-977701', '${CUSTOMER}',
           (select id from public.customer_addresses where customer_id = '${CUSTOMER}' order by id limit 1), 'phone', app.tenant_today('${DEMO_TENANT}') - 1, '${second}',
           (select id from public.workspace_stages where workspace_id = '${W.pharmacy}' and tag = 'completed' limit 1), '${staffIds["demo.reception"]}', '${staffIds["demo.reception"]}',
           now() - interval '2 days', now() - interval '1 day', '${staffIds["demo.reception"]}'
    on conflict (id) do update set needs_text = excluded.needs_text;
    commit;`);
});

test("the front desk makes a recurring order on the customer page and records the yes", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const errors = watchErrors(page);

  await page.goto(`/customers/${CUSTOMER}`);
  await page.getByRole("link", { name: "New recurring order" }).click();
  await expect(page).toHaveURL(new RegExp(`/recurring/new\\?customer=${CUSTOMER}`));
  await page.waitForLoadState("networkidle");
  await everyWidth(page, "/recurring/new");

  // Nothing typed yet: the form says what is missing and saves nothing.
  await page.getByRole("button", { name: "Save recurring order" }).click();
  await expect(page.getByText("Write what is needed.")).toBeVisible();

  const place = page.getByRole("combobox", { name: "Clinic" });
  if (await place.isVisible()) await place.selectOption(NORTH);
  await page.getByRole("combobox", { name: "Workspace" }).selectOption(W.pharmacy);
  await page.getByRole("textbox", { name: "What is needed" }).fill(need);
  await page.getByRole("combobox", { name: "Days, weeks or months" }).selectOption("week");
  await page.getByLabel("First day").fill(openDay(1));
  await page.getByRole("spinbutton", { name: "Days in advance" }).fill("9");
  await page.getByRole("textbox", { name: "Expected amount" }).fill("450");
  await expect(page.getByRole("region", { name: "The first dates" }).locator("li")).toHaveCount(6);
  await page.getByRole("button", { name: "Save recurring order" }).click();
  await page.waitForURL(/\/recurring\/[0-9a-f-]{36}$/);
  plan = /recurring\/([0-9a-f-]{36})$/.exec(page.url())![1]!;

  await expect(page.getByText("These dates count once the customer says yes.")).toBeVisible();
  // Before the yes HomeDesk makes nothing.
  sql("select app.run_recurring_orders()");
  expect(sql(`select count(*) from public.jobs where recurring_plan_id = '${plan}'`)).toBe("0");

  // The call is on the list of calls to make, and opens with what to say.
  await page.goto("/recurring?tab=calls");
  const item = sql(
    `select id from public.follow_up_items where recurring_plan_id = '${plan}' and kind = 'recurring_confirm'`,
  );
  const call = page.locator(`main a[href="/recurring/calls/${item}"]`);
  await expect(call).toBeVisible();
  await everyWidth(page, "/recurring?tab=calls");
  await call.click();
  await expect(page).toHaveURL(/\/recurring\/calls\//);
  await page.waitForLoadState("networkidle");
  await everyWidth(page, "/recurring/calls");
  await page.getByRole("button", { name: "Customer said yes" }).click();
  await page.getByRole("button", { name: "Save the call" }).click();
  await expect.poll(() => planRow("status")).toBe("active");
  expect(errors).toEqual([]);
  await ctx.close();
});

test("HomeDesk makes the order, and the order and its plan lead to each other", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  // The same call that runs every minute; it may already have run by itself.
  sql("select app.run_recurring_orders()");
  order = sql(
    `select id from public.jobs where recurring_plan_id = '${plan}' order by recurring_for_on limit 1`,
  );
  expect(order).not.toBe("");
  const number = sql(`select job_number from public.jobs where id = '${order}'`);

  const ctx = await contextAs(browser, baseURL!, "demo.reception");
  const page = await ctx.newPage();
  const errors = watchErrors(page);
  await page.goto(`/recurring/${plan}`);
  const toOrder = page.getByRole("link", { name: number, exact: true });
  await untilLive(toOrder);
  await toOrder.click();
  await expect(page).toHaveURL(new RegExp(`/jobs/${order}`));
  await expect(page.getByText(/Made by a recurring order, planned for/)).toBeVisible();
  await expect(page.getByText(need).first()).toBeVisible();
  await everyWidth(page, "/jobs of a recurring order");
  await page.getByRole("link", { name: "Open the recurring order" }).click();
  await expect(page).toHaveURL(new RegExp(`/recurring/${plan}`));

  // Running it again adds none.
  const made = sql(`select count(*) from public.jobs where recurring_plan_id = '${plan}'`);
  sql("select app.run_recurring_orders()");
  expect(sql(`select count(*) from public.jobs where recurring_plan_id = '${plan}'`)).toBe(made);
  expect(errors).toEqual([]);
  await ctx.close();
});

test("on a phone: skip a date, move a date, add the approval, pause and resume", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(150_000);
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 360, height: 780 },
  });
  const page = await ctx.newPage();
  const errors = watchErrors(page);
  await page.goto(`/recurring/${plan}`);
  await page.waitForLoadState("networkidle");
  await everyWidth(page, "/recurring/[id]");
  await page.setViewportSize({ width: 360, height: 780 });

  const reason = page.getByRole("textbox", { name: "Reason" });
  await page
    .getByRole("button", { name: /^Skip / })
    .first()
    .click();
  await expect(page.getByRole("button", { name: "Skip this date" })).toBeDisabled();
  await reason.fill("Away that week");
  await page.getByRole("button", { name: "Skip this date" }).click();
  await expect(page.getByText(/: skipped$/)).toBeVisible();

  await page
    .getByRole("button", { name: /^Move / })
    .nth(1)
    .click();
  const day = openDay(24);
  await page.getByLabel("New date").fill(day);
  await reason.fill("Asked for another day");
  await expectNoSidewaysScroll(page, 360, "the move question");
  await page.getByRole("button", { name: "Move this date" }).click();
  await expect(page.getByText(/, moved from /).first()).toBeVisible();
  expect(
    sql(
      `select string_agg(coalesce(new_on::text, 'skipped'), ' ' order by original_on) from public.recurring_plan_dates where plan_id = '${plan}'`,
    ),
  ).toBe(`skipped ${day}`);

  await page.locator('input[type="file"]').setInputFiles({
    name: "approval.png",
    mimeType: "image/png",
    buffer: Buffer.from(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
      "base64",
    ),
  });
  await expect(page.getByText("approval.png")).toBeVisible({ timeout: 20_000 });
  await everyWidth(page, "/recurring/[id] with an approval");
  await page.setViewportSize({ width: 360, height: 780 });

  await page.getByRole("button", { name: "Pause", exact: true }).click();
  await reason.fill("Customer is travelling");
  await page.getByRole("dialog").getByRole("button", { name: "Pause", exact: true }).click();
  await expect(page.getByText("Paused by a person.")).toBeVisible();
  await page.getByRole("button", { name: "Resume", exact: true }).click();
  await reason.fill("Back home");
  await page.getByRole("dialog").getByRole("button", { name: "Resume", exact: true }).click();
  await expect(page.getByText("Paused by a person.")).toHaveCount(0);
  expect(planRow("status")).toBe("active");
  expect(errors).toEqual([]);
  await ctx.close();
});

test("a finished order is repeated; the customer says no and stands on the list of those", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.manager", {
    viewport: { width: 768, height: 900 },
  });
  const page = await ctx.newPage();
  const errors = watchErrors(page);
  await page.goto(`/jobs/${FINISHED}`);
  await page.getByRole("link", { name: "Make this repeat" }).click();
  await expect(page.getByText("Copied from order PD-977701.")).toBeVisible();
  await expect(page.getByRole("textbox", { name: "What is needed" })).toHaveValue(second);
  await page.getByRole("button", { name: "Save recurring order" }).click();
  await page.waitForURL(/\/recurring\/[0-9a-f-]{36}$/);
  await page.getByRole("link", { name: "Open", exact: true }).first().click();
  await page.getByRole("button", { name: "Customer said no" }).click();
  await page.getByRole("combobox", { name: "Why not?" }).selectOption("price");
  await page.getByLabel("Call back on").fill(openDay(40));
  await page.getByRole("button", { name: "Save the call" }).click();
  await expect(page.getByText("Saved: Customer said no.")).toBeVisible();

  await page.goto("/recurring?tab=declined");
  await expect(page.getByText(second).first()).toBeVisible();
  await expect(page.getByText(/Call back on/).first()).toBeVisible();
  await everyWidth(page, "/recurring?tab=declined");
  await page.goto("/recurring");
  await expect(page.getByText(need).first()).toBeVisible();
  await everyWidth(page, "/recurring");
  expect(errors).toEqual([]);
  await ctx.close();
});

test("a reminder call becomes an order that starts with what was agreed", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const words = `Browser test: ask about the refill ${tag}`;
  // A reminder the customer said yes to, due today: the way to it is tested above.
  const reminder = sql(
    `insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id, repeat_every, repeat_unit, first_on, began_on, ends_on, days_ahead, needs_text, signed_by_staff_id, status, confirmed_at, next_on, due_on, created_by)
     select '${DEMO_TENANT}', '${NORTH}', '${W.pharmacy}', '${CUSTOMER}', 'reminder', (select id from public.customer_addresses where customer_id = '${CUSTOMER}' order by id limit 1),
            4, 'week', d, d, d + 100, 0, '${words}', '${staffIds["demo.reception"]}', 'active', now(), d, d, '${staffIds["demo.reception"]}'
     from (select app.tenant_today('${DEMO_TENANT}') as d) x returning id`,
  );
  sql("select app.run_recurring_orders()");
  const item = sql(
    `select id from public.follow_up_items where recurring_plan_id = '${reminder}' and kind = 'reminder_plan_call'`,
  );
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 360, height: 780 },
  });
  const page = await ctx.newPage();
  const errors = watchErrors(page);
  // What could not be linked is said on the call, also when the way leads over the follow-up list.
  await page.goto(`/follow-ups/${item}?unlinked=failed&job=${FINISHED}`);
  await expect(page).toHaveURL(new RegExp(`/recurring/calls/${item}\\?.*job=${FINISHED}`));
  await expect(page.locator(`main a[href="/jobs/${FINISHED}"]`)).toBeVisible();
  await everyWidth(page, "/recurring/calls of a reminder");
  await page.setViewportSize({ width: 360, height: 780 });

  await page.getByRole("link", { name: "Yes, make the order now" }).click();
  await expect(page).toHaveURL(new RegExp(`/follow-ups/${item}/convert`));
  await expect(page.getByRole("textbox", { name: "What is needed" })).toHaveValue(words);
  await page.waitForLoadState("networkidle");
  const typed = page.getByRole("button", { name: "Typed address only" });
  if (await typed.isVisible()) await typed.click();
  await page.getByRole("button", { name: "Save entry" }).click();
  // The tests above left open orders of this customer: a second one the same day needs a reason.
  const why = page.getByRole("textbox", { name: "Why is this a new job?" });
  await expect(why).toBeVisible();
  await why.fill("Refill, not the standing order");
  await page.getByRole("button", { name: "Continue anyway" }).click();
  await page.waitForURL(/\/jobs\/[0-9a-f-]{36}/, { timeout: 20_000 });
  const id = /\/jobs\/([0-9a-f-]{36})/.exec(page.url())![1]!;
  expect(sql(`select address_id is not null from public.jobs where id = '${id}'`)).toBe("t");
  expect(
    sql(`select status || ' ' || outcome from public.follow_up_items where id = '${item}'`),
  ).toBe("done interested_convert");
  await page.goto(`/recurring/${reminder}`);
  await expect(page.locator(`main a[href="/jobs/${id}"]`)).toBeVisible();
  expect(errors).toEqual([]);
  await ctx.close();
});

test("the Owner sees it all; field staff see no recurring orders", async ({ browser, baseURL }) => {
  const owner = await contextAs(browser, baseURL!, "demo.owner");
  const page = await owner.newPage();
  await page.goto(`/recurring/${plan}`);
  await expect(page.getByRole("heading", { name: "Coming dates" })).toBeVisible();
  await owner.close();

  const field = await contextAs(browser, baseURL!, "demo.field1");
  const phone = await field.newPage();
  await phone.goto("/recurring");
  await expect(phone).not.toHaveURL(/\/recurring/);
  await phone.goto(`/recurring/${plan}`);
  await expect(phone.getByRole("heading", { name: "Coming dates" })).toHaveCount(0);
  await expect(phone.getByText(need)).toHaveCount(0);
  await field.close();
});
