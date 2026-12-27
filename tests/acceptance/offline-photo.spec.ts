import { expect, test, type Page } from "@playwright/test";
import {
  SEPT_TENANT_ID,
  W,
  contextAs,
  expectNoSidewaysScroll,
  firstEntry,
  freshMobile,
  phone,
  sql,
} from "./helpers";
import { untilLive } from "../e2e/live";

// A field person without a connection takes the proof photo and finishes the order. The photo goes
// first, however often the line drops, and the order is finished only when it has arrived (DL-6217).
test.use({ actionTimeout: 15_000 });

const png = {
  name: "door.png",
  mimeType: "image/png",
  buffer: Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
    "base64",
  ),
};
const CHANGES = "**/api/offline/sync";
const UPLOAD = "**/storage/v1/object/upload/sign/**";

let workspace = "";
test.beforeAll(() => {
  const letter = () => String.fromCharCode(65 + Math.floor(Math.random() * 26));
  workspace = sql(
    `insert into public.workspaces (tenant_id, display_name, workspace_type, job_number_prefix, sort_order, proof_of_delivery)
     select tenant_id, 'Photo first ${Date.now() % 100000}', 'product_delivery', 'F${letter()}${letter()}${letter()}', 81, 'photo'
     from public.workspaces where id = '${W.septDeliveries}' returning id`,
  );
  sql(
    `insert into public.branch_workspaces (tenant_id, branch_id, workspace_id, is_enabled)
     select tenant_id, branch_id, '${workspace}', true from public.branch_workspaces
     where workspace_id = '${W.septDeliveries}' and is_enabled
     on conflict (branch_id, workspace_id) do update set is_enabled = true`,
  );
  sql(
    `update public.tenant_settings set is_offline_mode_on = true where tenant_id = '${SEPT_TENANT_ID}'`,
  );
});
test.afterAll(() => {
  sql(
    `update public.tenant_settings set is_offline_mode_on = false where tenant_id = '${SEPT_TENANT_ID}'`,
  );
  sql(`update public.workspaces set is_active = false where id = '${workspace}'`);
});

test("the proof photo goes first, and the order is finished when it has arrived", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const desk = await contextAs(browser, baseURL!, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, workspace, {
    mobile: freshMobile(),
    name: "Photo First",
    needs: "One box",
  });
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  await page.goto(`/jobs/${id}`);
  const none = page.getByRole("button", { name: "No invoice for this job" });
  await untilLive(none);
  await none.click();
  await page.getByRole("dialog").getByRole("textbox", { name: "Reason" }).fill("Free sample");
  await page.getByRole("dialog").getByRole("button", { name: "Mark as no invoice" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  await page.goto(`/jobs/${id}/dispatch`);
  await page
    .getByRole("combobox", { name: "Assigned staff" })
    .selectOption({ label: "Test Field" });
  await page.getByRole("button", { name: "Dispatch", exact: true }).click();
  await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();
  await desk.close();

  const state = () =>
    sql(
      `select s.tag || ' ' || (select count(*) from public.attachments a where a.job_id = j.id and a.deleted_at is null) || ' '
              || (select count(*) from public.attachments a where a.job_id = j.id and a.deleted_at is null and app.order_upload_is_stored(a.storage_path, a.size_bytes))
       from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
    );

  const field = await contextAs(browser, baseURL!, "sept.field1", phone);
  const fp: Page = await field.newPage();
  await fp.goto(`/field/jobs/${id}`);
  await fp.getByRole("button", { name: /Deliver this order|Start job/ }).click();
  await expect(fp.getByRole("button", { name: "Complete", exact: true })).toBeVisible();
  // The phone keeps today's orders and the page it shows without a connection.
  await fp.goto("/field");
  await expect
    .poll(() => fp.evaluate(async () => Boolean(await caches.match("/offline"))), {
      timeout: 30_000,
    })
    .toBe(true);
  await fp.goto("/offline");
  // Read again after the start, so the phone knows that the order is on its way.
  const stage = sql(
    `select name from public.workspace_stages where workspace_id = '${workspace}' and tag = 'in_progress'`,
  );
  await expect(fp.getByRole("button", { name: new RegExp(number) })).toContainText(stage);

  await test.step("without a connection", async () => {
    await field.setOffline(true);
    await fp.goto("/offline");
    await expect(fp.getByText("You are offline", { exact: true })).toBeVisible();
    await fp.getByRole("button", { name: new RegExp(number) }).click();
    await fp.getByRole("button", { name: "Complete", exact: true }).click();
    const box = fp.getByRole("dialog");
    await expect(box).toContainText("This job needs a proof photo. Take it now");
    await expect(box.getByRole("button", { name: "Yes, complete" })).toBeDisabled();
    for (const width of [320, 360, 390]) await expectNoSidewaysScroll(fp, width, "offline finish");
    await fp.locator('input[type="file"]').setInputFiles(png);
    await expect(box).not.toContainText("This job needs a proof photo");
    await box.getByRole("button", { name: "Yes, complete" }).click();
    await expect(fp.getByRole("heading", { name: "Waiting to send (2)" })).toBeVisible();
  });

  await test.step("the line drops in the middle of the photo", async () => {
    let tries = 0;
    await fp.route(UPLOAD, (route) => {
      tries += 1;
      return route.abort("connectionreset");
    });
    await field.setOffline(false);
    await expect.poll(() => tries).toBeGreaterThan(0);
    await expect(fp.getByRole("button", { name: "Send now" })).toBeEnabled();
    await expect(fp.getByRole("heading", { name: "Waiting to send (2)" })).toBeVisible();
    expect(state()).toBe("in_progress 1 0");
  });

  await test.step("the picture arrives, but the phone never hears it", async () => {
    await fp.unroute(UPLOAD);
    await fp.route(UPLOAD, async (route) => {
      await route.fetch();
      await route.abort("connectionreset");
    });
    await fp.getByRole("button", { name: "Send now" }).click();
    await expect.poll(state).toBe("in_progress 1 1");
    await expect(fp.getByRole("button", { name: "Send now" })).toBeEnabled();
  });

  await test.step("the next try finishes the order, with one photo", async () => {
    await fp.unroute(UPLOAD);
    await fp.getByRole("button", { name: "Send now" }).click();
    await expect.poll(state).toBe("completed 1 1");
    await expect(fp.getByRole("heading", { name: /Waiting to send/ })).toHaveCount(0);
  });
  await field.close();
});

// Phase 3 section 15: the rest of a field person's day without a connection. The order is started,
// money is taken and a note is written. The first answer about it all is lost on the way back, so
// the phone sends everything again: the money is there once (P3-149 to P3-152, P3-156).
test("a start, money and a note made without a connection arrive once", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const desk = await contextAs(browser, baseURL!, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, workspace, {
    mobile: freshMobile(),
    name: "No Line",
    needs: "One box",
  });
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  await page.goto(`/jobs/${id}`);
  const invoice = page.getByRole("button", { name: "Add invoice row" });
  await untilLive(invoice);
  await invoice.click();
  const bill = page.getByRole("dialog");
  await bill.getByRole("textbox", { name: "Invoice number" }).fill(`OFF-${Date.now()}`);
  await bill.getByRole("textbox", { name: "Amount" }).fill("120.50");
  await bill.getByRole("button", { name: "Save", exact: true }).click();
  await expect(bill).toHaveCount(0);
  await page.goto(`/jobs/${id}/dispatch`);
  await page
    .getByRole("combobox", { name: "Assigned staff" })
    .selectOption({ label: "Test Field" });
  await page.getByRole("button", { name: "Dispatch", exact: true }).click();
  await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();
  await desk.close();
  const state = () =>
    sql(
      `select s.tag || ' ' || coalesce(j.proof_note, '-') || ' '
              || (select count(*) || ' ' || coalesce(sum(p.amount), 0) from public.payments p where p.job_id = j.id)
       from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
    );

  const field = await contextAs(browser, baseURL!, "sept.field1", phone);
  const fp: Page = await field.newPage();
  await fp.goto("/field");
  await expect
    .poll(() => fp.evaluate(async () => Boolean(await caches.match("/offline"))), {
      timeout: 30_000,
    })
    .toBe(true);
  await fp.goto("/offline");
  await expect(fp.getByRole("button", { name: new RegExp(number) })).toBeVisible();

  await field.setOffline(true);
  // The usual address: without a connection the phone shows its own copy.
  await fp.goto("/field");
  await expect(fp.getByText("You are offline", { exact: true })).toBeVisible();
  await fp.getByRole("button", { name: new RegExp(number) }).click();
  await fp.getByRole("button", { name: /Deliver this order|Start job/ }).click();
  // An amount opens the number keypad of the phone (P1B-188).
  await expect(fp.getByRole("textbox", { name: "Amount" })).toHaveAttribute("inputmode", "decimal");
  await fp.getByRole("textbox", { name: "Amount" }).fill("120.50");
  await fp.getByRole("button", { name: "Save payment" }).click();
  await expect(fp.getByText(/Payment saved on this phone/)).toBeVisible();
  await fp.getByRole("textbox", { name: /note/i }).fill("Left with the guard");
  await fp.getByRole("button", { name: "Save note" }).click();
  await expect(fp.getByText("Note saved on this phone.")).toBeVisible();
  await fp.getByRole("button", { name: "All jobs" }).click();
  await expect(fp.getByRole("heading", { name: "Waiting to send (3)" })).toBeVisible();
  for (const width of [320, 360, 390]) await expectNoSidewaysScroll(fp, width, "offline list");

  let lost = 0;
  await fp.route(CHANGES, async (route) => {
    lost += 1;
    await route.fetch();
    await route.abort("connectionreset");
  });
  await field.setOffline(false);
  await expect.poll(() => lost).toBeGreaterThan(0);
  await expect(fp.getByRole("button", { name: "Send now" })).toBeEnabled();
  await fp.unroute(CHANGES);
  await fp.getByRole("button", { name: "Send now" }).click();
  await expect(fp.getByRole("heading", { name: /Waiting to send/ })).toHaveCount(0);
  expect(state()).toBe("in_progress Left with the guard 1 120.50");
  await field.close();
});
