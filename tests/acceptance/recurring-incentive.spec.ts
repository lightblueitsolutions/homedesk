import { expect, test, type Browser, type Page } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// The incentive for signing a customer up for a recurring order (DL-6210 to DL-6214): the Owner makes
// the rule, the signer leaves, the Owner lets it go on for somebody else, and the reports say the same.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const TENANT = "d1000000-0000-4000-8000-000000000000";
const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const VISITS = "d1a00000-0000-4000-8000-000000000003";
const OWNER = "d1c00000-0000-4000-8000-000000000001";
const FIELD1 = "d1c00000-0000-4000-8000-000000000006";
const RUN = String(Date.now()).slice(-6);
const RULE = `Acceptance sign-ups ${RUN}`;
const CUSTOMER = `Recurring walk ${RUN}`;
const SIGNER = `Gone Signer ${RUN}`;
const today = () => sql(`select app.tenant_today('${TENANT}')`);
let plan = "";
let signer = "";
let field1 = "";

test.beforeAll(() => {
  field1 = sql(`select full_name from public.staff_profiles where id = '${FIELD1}'`);
  signer = sql(
    `insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id, created_by)
     select '${TENANT}', '${SIGNER}', 'gone.${RUN}', '+91${freshMobile()}', role_id, '${OWNER}' from public.staff_profiles where id = '${FIELD1}' returning id`,
  );
  const customer = sql(
    `insert into public.customers (tenant_id, mobile, name) values ('${TENANT}', '+91${freshMobile()}', '${CUSTOMER}') returning id`,
  );
  const address = sql(
    `insert into public.customer_addresses (tenant_id, customer_id, address_line1, city, state_code, country_code, pin_code, is_default)
     values ('${TENANT}', '${customer}', '1 Recurring Road', 'Kochi', 'IN-KL', 'IN', '682001', true) returning id`,
  );
  plan = sql(
    `insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id, repeat_every, repeat_unit, first_on, began_on, ends_on,
                                         days_ahead, needs_text, signed_by_staff_id, status, confirmed_at, next_on, due_on, created_by)
     select '${TENANT}', '${BRANCH}', '${VISITS}', '${customer}', 'standing_order', '${address}', 1, 'week', d, d, d + 90, 0, 'Weekly visit', '${signer}', 'active', now(),
            d + 7, d + 7, '${OWNER}' from (select app.tenant_today('${TENANT}') as d) t returning id`,
  );
});
test.afterAll(() => {
  // Nothing of this walk pays or brings orders after it.
  sql(
    `update public.incentive_rules set is_active = false where tenant_id = '${TENANT}' and rule_name = '${RULE}'`,
  );
  sql(
    `update public.recurring_plans set status = 'paused', pause_kind = 'person' where id = '${plan}'`,
  );
});

const WIDTHS = [360, 768, 1280];
async function fits(page: Page, label: string) {
  const back = page.viewportSize()!;
  for (const width of WIDTHS) await expectNoSidewaysScroll(page, width, label);
  await page.setViewportSize(back);
}
async function open(browser: Browser, baseURL: string, who: string, path: string) {
  const ctx = await contextAs(browser, baseURL, who, { viewport: { width: 1280, height: 900 } });
  const page = await ctx.newPage();
  await page.goto(path);
  return page;
}
/** An order of the plan for this day, completed now. */
function complete(inDays: number): string {
  const job = sql(
    `select app.recurring_place(p, p.first_on + ${inDays}, p.first_on + ${inDays}) from public.recurring_plans p where p.id = '${plan}'`,
  );
  sql(
    `update public.jobs set completed_at = clock_timestamp(), completed_by = '${OWNER}', stage_changed_at = now(),
            stage_id = (select id from public.workspace_stages where workspace_id = '${VISITS}' and tag = 'completed' order by sort_order limit 1)
     where id = '${job}'`,
  );
  return sql(`select job_number from public.jobs where id = '${job}'`);
}

test("the Owner makes a rule for recurring orders", async ({ browser, baseURL }) => {
  const page = await open(browser, baseURL!, "demo.owner", "/earnings/rules");
  const make = page.getByRole("button", { name: "New rule" });
  await untilLive(make);
  await make.click();
  await page.getByRole("textbox", { name: "Rule name" }).fill(RULE);
  await page.getByRole("button", { name: "Recurring order", exact: true }).click();
  await page.getByRole("textbox", { name: "Amount for the first job" }).fill("50");
  await page.getByRole("textbox", { name: "Amount for each later job" }).fill("20");
  await page
    .getByRole("switch", {
      name: sql(`select display_name from public.workspaces where id = '${VISITS}'`),
      exact: true,
    })
    .click();
  await fits(page, "recurring rule");
  await page.getByRole("button", { name: "Save rule" }).click();
  const row = page.getByRole("listitem").filter({ hasText: RULE });
  await expect(row).toContainText(/50\.00 for the first job, .*20\.00 for each later one/);
  await fits(page, "rules with a recurring one");
  await page.context().close();
});

test("the first job gives the first amount, then the signer leaves", async ({
  browser,
  baseURL,
}) => {
  const first = complete(7);
  sql(
    `update public.staff_profiles set status = 'disabled', disabled_at = clock_timestamp() where id = '${signer}'`,
  );
  const unpaid = complete(14);
  const page = await open(browser, baseURL!, "demo.owner", "/earnings/lines");
  await expect(page.getByRole("listitem").filter({ hasText: first })).toContainText("First job");
  await expect(page.getByRole("listitem").filter({ hasText: unpaid })).toHaveCount(0);
  await fits(page, "lines of recurring orders");
  await page.context().close();
});

test("the Owner lets it go on for somebody else, once", async ({ browser, baseURL }) => {
  const page = await open(browser, baseURL!, "demo.owner", "/earnings/rules");
  const row = page.getByRole("listitem").filter({ hasText: CUSTOMER });
  await expect(row).toContainText(`Signed up by ${SIGNER}`);
  await expect(row).toContainText("Stopped");
  await expect(row.getByRole("link", { name: "Open recurring order" })).toHaveAttribute(
    "href",
    `/recurring/${plan}`,
  );
  await fits(page, "recurring orders of people who left");
  const go = row.getByRole("button", { name: "Continue" });
  await untilLive(go);
  await go.click();
  const dialog = page.getByRole("dialog");
  await dialog.getByRole("combobox", { name: "Who gets it" }).selectOption({ label: field1 });
  await expect(dialog.getByRole("button", { name: "Continue" })).toBeDisabled();
  await dialog.getByRole("textbox", { name: "Reason" }).fill("Looks after this customer now");
  await fits(page, "continue window");
  await dialog.getByRole("button", { name: "Continue" }).click();
  await expect(dialog).toBeHidden();
  await expect(row).toContainText("Looks after this customer now");
  await expect(row.getByRole("button", { name: "Continue" })).toHaveCount(0);

  const later = complete(21);
  await page.goto("/earnings/lines");
  const line = page.getByRole("listitem").filter({ hasText: later });
  await expect(line).toContainText("Later job");
  await expect(line).toContainText(field1);
  await expect(line).toContainText("20.00");
  await page.context().close();
});

test("nobody but the Owner sees or decides it", async ({ browser, baseURL }) => {
  const page = await open(browser, baseURL!, "demo.manager", "/earnings/rules");
  await expect(page.getByText(CUSTOMER)).toHaveCount(0);
  await page.context().close();
});

test("the report of disputes opens and fits", async ({ browser, baseURL }) => {
  const page = await open(
    browser,
    baseURL!,
    "demo.owner",
    `/reports/incentive_disputes?from=${today()}&to=${today()}`,
  );
  await expect(page.getByRole("heading", { name: "Incentive disputes", level: 1 })).toBeVisible();
  await fits(page, "report of disputes");
  await page.context().close();
});
