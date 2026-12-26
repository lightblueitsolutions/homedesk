import { expect, test } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, fillAddress, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// What a Quick Entry left out is filled in on the order page, and the address typed there stays
// when the mobile number turns out to be a customer who is already on the list (DL-5419).
test.use({ actionTimeout: 15_000 });

const TENANT = "d1000000-0000-4000-8000-000000000000";
const DESK = "d1c00000-0000-4000-8000-000000000003";

test("need, time window and address are added to a Quick Entry, then the mobile", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(90_000);
  const mobile = freshMobile();
  sql(
    `insert into public.customers (tenant_id, name, mobile, created_by)
     values ('${TENANT}', 'Edit Request Known', '+91${mobile}', '${DESK}')`,
  );
  const walkIn = sql(
    `insert into public.customers (tenant_id, name, created_by) values ('${TENANT}', 'Edit Request', '${DESK}') returning id`,
  );
  const id = sql(
    `insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, is_number_pending,
                              order_source, needs_text, requested_on, stage_id, created_by, first_entry_by)
     select '${TENANT}', 'd1b00000-0000-4000-8000-000000000001', s.workspace_id, 'PD-9${String(Date.now()).slice(-7)}',
            '${walkIn}', true, 'phone', 'Quick entry', current_date - 3, s.id, '${DESK}', '${DESK}'
     from public.workspace_stages s
     where s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'new' order by s.sort_order limit 1
     returning id`,
  );
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  await page.goto(`/jobs/${id}`);
  const edit = page.getByRole("button", { name: "Edit request" });
  await untilLive(edit);
  await edit.click();
  const dialog = page.getByRole("dialog");
  await dialog.getByRole("textbox", { name: "What is needed" }).fill("Two boxes");
  await dialog.getByRole("textbox", { name: "Time window" }).fill("4 to 6 PM");
  await dialog
    .getByRole("combobox", { name: "Address", exact: true })
    .selectOption({ label: "Add a new address" });
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "edit request");
  await fillAddress(page, "7 Edit Lane");
  await dialog.getByRole("button", { name: "Save" }).click();
  await expect(dialog).toBeHidden();
  const main = page.getByRole("main");
  for (const text of ["Two boxes", "4 to 6 PM", "7 Edit Lane"])
    await expect(main).toContainText(text);

  // The number belongs to a customer who is already there: the address goes along.
  await main.getByRole("textbox", { name: "Mobile" }).fill(mobile);
  await main.getByRole("button", { name: "Add mobile number" }).click();
  await expect(main).toContainText("Edit Request Known");
  await expect(main).toContainText("7 Edit Lane");
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "order page");

  // Somebody else changes the time while the window is open: it is not overwritten, and shown behind.
  await edit.click();
  sql(`update public.jobs set requested_window = 'After 8 PM' where id = '${id}'`);
  await dialog.getByRole("textbox", { name: "Time window" }).fill("Noon");
  await dialog
    .getByRole("combobox", { name: "Address", exact: true })
    .selectOption({ label: "Add a new address" });
  await expect(dialog).toContainText("exact point of the old address do not go along");
  await dialog.getByRole("combobox", { name: "Address", exact: true }).selectOption({ index: 0 });
  await dialog.getByRole("button", { name: "Save" }).click();
  await expect(dialog).toContainText("Somebody changed this order while this window was open");
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "refused edit");
  await dialog.getByRole("button", { name: "Close" }).last().click();
  await expect(main).toContainText("After 8 PM");
  await ctx.close();
});
