import { expect, test, type Browser, type Page } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, phone, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// An incentive is disputed, decided, paid, corrected, and follows the person who really did the
// order (DL-6201 to DL-6209). Each step is done by the person who does it at work.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const TENANT = "d1000000-0000-4000-8000-000000000000";
const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const VISITS = "d1a00000-0000-4000-8000-000000000003";
const MANAGER = "d1c00000-0000-4000-8000-000000000002";
const DESK = "d1c00000-0000-4000-8000-000000000003";
const FIELD1 = "d1c00000-0000-4000-8000-000000000006";
const RUN = String(Date.now()).slice(-6);
const RULE = `Acceptance visit incentive ${RUN}`;
const NUMBER = `IV-7${RUN}`;
let order = "";

test.beforeAll(() => {
  sql(
    `insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from, is_active, created_by)
     values ('${TENANT}', '${RULE}', array['${VISITS}']::uuid[], 'flat_per_job', 300,
             app.tenant_today('${TENANT}') - 1, true, 'd1c00000-0000-4000-8000-000000000001')`,
  );
  order = sql(
    `insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                              needs_text, stage_id, first_entry_by, created_by)
     select '${TENANT}', '${BRANCH}', '${VISITS}', '${NUMBER}',
            (select id from public.customers where tenant_id = '${TENANT}' order by created_at limit 1), 'phone',
            app.tenant_today('${TENANT}'), 'Dispute walk', s.id, '${DESK}', '${DESK}'
     from public.workspace_stages s where s.workspace_id = '${VISITS}' and s.tag = 'new' order by s.sort_order limit 1
     returning id`,
  );
  sql(
    `insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
     values ('${TENANT}', '${order}', '${FIELD1}', 'assigned', '${MANAGER}')`,
  );
  sql(
    `update public.jobs set completed_at = now(), completed_by = '${MANAGER}', stage_changed_at = now(),
            stage_id = (select id from public.workspace_stages where workspace_id = '${VISITS}' and tag = 'completed'
                        order by sort_order limit 1)
     where id = '${order}'`,
  );
});
test.afterAll(() => {
  // Later orders of this company earn nothing from the walk's rule.
  sql(
    `update public.incentive_rules set is_active = false where tenant_id = '${TENANT}' and rule_name = '${RULE}'`,
  );
});

const WIDTHS = [360, 768, 1280];
async function fits(page: Page, label: string) {
  const back = page.viewportSize()!;
  for (const width of WIDTHS) await expectNoSidewaysScroll(page, width, label);
  await page.setViewportSize(back);
}
async function open(
  browser: Browser,
  baseURL: string,
  who: string,
  path: string,
  options: Parameters<typeof contextAs>[3] = { viewport: { width: 1280, height: 900 } },
) {
  const ctx = await contextAs(browser, baseURL, who, options);
  const page = await ctx.newPage();
  await page.goto(path);
  return page;
}
const row = (page: Page, text: string | RegExp = "") =>
  page.getByRole("listitem").filter({ hasText: NUMBER }).filter({ hasText: text });

test("the person disputes their incentive on the phone", async ({ browser, baseURL }) => {
  const page = await open(browser, baseURL!, "demo.field1", "/field/earnings", phone);
  const press = row(page).getByRole("button", { name: "Dispute" });
  await untilLive(press);
  await press.click();
  const dialog = page.getByRole("dialog");
  await expect(dialog.getByRole("button", { name: "Send dispute" })).toBeDisabled();
  await dialog.getByRole("textbox", { name: "What is not right" }).fill("It was a long visit");
  await fits(page, "dispute window");
  await dialog.getByRole("button", { name: "Send dispute" }).click();
  await expect(page.getByRole("status")).toContainText("Your dispute was sent");
  await expect(row(page)).toContainText("It was a long visit");
  await expect(row(page).getByRole("button", { name: "Dispute" })).toHaveCount(0);
  await fits(page, "my earnings with a dispute");
  await page.context().close();
});

test("the manager decides it, and cannot also pay what they raised", async ({
  browser,
  baseURL,
}) => {
  const page = await open(browser, baseURL!, "demo.manager", "/earnings/lines?status=disputed");
  const decide = row(page).getByRole("button", { name: "Decide dispute" });
  await untilLive(decide);
  await fits(page, "disputed lines");
  await decide.click();
  const dialog = page.getByRole("dialog");
  await dialog.getByRole("combobox", { name: "Decision" }).selectOption("change");
  await dialog.getByRole("textbox", { name: "New amount" }).fill("350");
  await expect(dialog).toContainText("somebody else must mark it paid");
  const save = dialog.getByRole("button", { name: "Save decision" });
  await expect(save).toBeDisabled();
  await dialog.getByRole("textbox", { name: "Note to the person" }).fill("Fifty more, agreed");
  await fits(page, "decide window");
  await save.click();
  await expect(dialog).toBeHidden();
  await page.goto("/earnings/lines?status=approved");
  await expect(row(page)).toContainText("350.00");
  await expect(row(page)).toContainText("somebody else must mark it paid");
  await expect(row(page).getByRole("switch")).toHaveCount(0);
  await page.context().close();
});

test("the cashier sees what the payment comes to, then marks it paid", async ({
  browser,
  baseURL,
}) => {
  const page = await open(browser, baseURL!, "demo.cashier", "/earnings/lines?status=approved");
  const pick = row(page).getByRole("switch");
  await untilLive(pick);
  await pick.click();
  await page.getByRole("button", { name: "Mark settled" }).click();
  const dialog = page.getByRole("dialog");
  await expect(dialog).toContainText(/Total to mark settled: .*350\.00/);
  await fits(page, "payment window");
  await dialog.getByRole("button", { name: "Mark settled" }).click();
  await expect(dialog).toBeHidden();
  await expect(row(page)).toHaveCount(0);
  await page.context().close();
});

test("a paid incentive is corrected, and the person sees it before payday", async ({
  browser,
  baseURL,
}) => {
  const page = await open(browser, baseURL!, "demo.manager", "/earnings/lines?status=settled");
  const correct = row(page).getByRole("button", { name: "Correct" });
  await untilLive(correct);
  await correct.click();
  const dialog = page.getByRole("dialog");
  await dialog.getByRole("textbox", { name: "Amount" }).fill("400");
  await dialog.getByRole("textbox", { name: "Reason" }).fill("Typed too high");
  await fits(page, "correction window");
  await dialog.getByRole("button", { name: "Save correction" }).click();
  await expect(dialog).toContainText("cannot take back more than was paid");
  await dialog.getByRole("textbox", { name: "Amount" }).fill("50");
  await dialog.getByRole("button", { name: "Save correction" }).click();
  await expect(dialog).toBeHidden();
  await page.context().close();

  const own = await open(browser, baseURL!, "demo.field1", "/field/earnings", phone);
  const waiting = own.getByRole("region", { name: "To be taken off your next payment" });
  await expect(waiting).toContainText("50.00");
  await expect(waiting).toContainText("Typed too high");
  await expect(own.getByRole("main")).toContainText("Fifty more, agreed");
  await fits(own, "my earnings with a correction");
  await own.context().close();
});

test("who did a finished order is corrected, and the incentive follows", async ({
  browser,
  baseURL,
}) => {
  const page = await open(browser, baseURL!, "demo.manager", `/jobs/${order}`);
  const fix = page.getByRole("button", { name: "Correct who did this order" });
  await untilLive(fix);
  await fix.click();
  const dialog = page.getByRole("dialog");
  const person = sql(
    `select full_name from public.staff_profiles where tenant_id = '${TENANT}' and username = 'demo.field2'`,
  );
  await dialog.getByRole("combobox", { name: "Done by" }).selectOption({ label: person });
  await dialog.getByRole("textbox", { name: "Reason" }).fill("Swapped on the day");
  await fits(page, "who did this order");
  await dialog.getByRole("button", { name: "Save correction" }).click();
  await expect(dialog).toBeHidden();
  await expect(page.getByRole("main")).toContainText("Swapped on the day");
  await fits(page, "order page after the correction");
  await page.context().close();

  // The other person earned the 300; the first gives back everything that was paid.
  expect(
    sql(
      `select string_agg(username || ' ' || total, ', ' order by username) from (
         select s.username, sum(app.incentive_to_pay(l)) as total
         from public.incentive_lines l join public.staff_profiles s on s.id = l.staff_id
         where l.job_id = '${order}' and l.status <> 'rejected' group by 1) x`,
    ),
  ).toBe("demo.field1 0.00, demo.field2 300.00");
  const other = await open(browser, baseURL!, "demo.field2", "/field/earnings", phone);
  await expect(row(other)).toContainText("300.00");
  await fits(other, "earnings of the other person");
  await other.context().close();
});

test("only people who may approve can be chosen as approver", async ({ browser, baseURL }) => {
  const page = await open(browser, baseURL!, "demo.owner", `/staff/${FIELD1}`);
  const list = page.getByRole("combobox", { name: "Incentive approver" });
  await expect(list).toBeVisible();
  const names = (await list.getByRole("option").allTextContents()).join("|");
  const name = (username: string) =>
    sql(
      `select full_name from public.staff_profiles where tenant_id = '${TENANT}' and username = '${username}'`,
    );
  expect(names).toContain(name("demo.manager"));
  expect(names).not.toContain(name("demo.cashier"));
  expect(names).not.toContain(name("demo.field2"));
  await fits(page, "staff page, Owner");
  await page.context().close();
});
