import { expect, test } from "@playwright/test";
import {
  W,
  contextAs,
  expectNoSidewaysScroll,
  firstEntry,
  freshMobile,
  phone,
  sql,
} from "./helpers";
import { untilLive } from "../e2e/live";

// A company's own detail that holds a photo can be filled at the desk and on the phone (DL-5409).
test.use({ actionTimeout: 15_000 });

const LABEL = `Meter photo ${Date.now() % 100000}`;
const png = {
  name: "meter.png",
  mimeType: "image/png",
  buffer: Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
    "base64",
  ),
};

// A workspace of its own: a required detail would stop the orders of the tests that run beside it.
let workspace = "";
test.beforeAll(() => {
  const letter = () => String.fromCharCode(65 + Math.floor(Math.random() * 26));
  const prefix = `Q${letter()}${letter()}${letter()}`;
  workspace = sql(
    `insert into public.workspaces (tenant_id, display_name, workspace_type, job_number_prefix, sort_order)
     select tenant_id, 'Workspace of ${LABEL}', 'product_delivery', '${prefix}', 80 from public.workspaces where id = '${W.pharmacy}'
     returning id`,
  );
  sql(
    `insert into public.branch_workspaces (tenant_id, branch_id, workspace_id, is_enabled)
     select tenant_id, branch_id, '${workspace}', true from public.branch_workspaces
     where workspace_id = '${W.pharmacy}' and is_enabled
     on conflict (branch_id, workspace_id) do update set is_enabled = true`,
  );
  sql(
    `insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, required_before_stage_id)
     select tenant_id, workspace_id, '${LABEL}', 'photo', id from public.workspace_stages
     where workspace_id = '${workspace}' and tag = 'completed'`,
  );
});
test.afterAll(() => {
  sql(`update public.workspaces set is_active = false where id = '${workspace}'`);
});

test("a photo detail is filled at the desk, then replaced on the phone", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const { id } = await firstEntry(page, workspace, {
    mobile: freshMobile(),
    name: "Photo Detail",
    needs: "One box",
  });
  const saved = () =>
    sql(
      `select a.mime_type || ' ' || v.value_attachment_id from public.job_custom_values v
       join public.workspace_custom_fields f on f.id = v.field_id
       join public.attachments a on a.id = v.value_attachment_id and a.job_id = v.job_id
       where v.job_id = '${id}' and f.label = '${LABEL}'`,
    );

  const box = page.locator(".jobs-field", { hasText: LABEL }).filter({ visible: true });

  await test.step("at the desk", async () => {
    await expect(box).toContainText("No photo yet");
    await box.locator('input[type="file"]').setInputFiles(png);
    await expect(box).toContainText("Photo added");
    expect(saved()).toContain("image/png");
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "order page");
  });

  await test.step("one of the photos of an order that has its five", async () => {
    const files = page.locator(".jobs-upload");
    for (let n = 2; n <= 5; n += 1) {
      await files
        .locator('input[type="file"]')
        .setInputFiles({ ...png, name: `more${n}-${"long".repeat(30)}.png` });
      await files.getByRole("button", { name: "Upload" }).click();
      await expect(page.getByText(new RegExp(`^more${n}-`))).toBeVisible();
    }
    await page.reload();
    const list = page.getByRole("combobox", { name: LABEL });
    await untilLive(list);
    await expect(box).toContainText("has all 5 of its photos");
    await list.selectOption({ index: 3 });
    await box.getByRole("button", { name: "Save" }).click();
    await expect
      .poll(() =>
        sql(
          `select a.file_name like 'more3-%' from public.job_custom_values v join public.attachments a on a.id = v.value_attachment_id where v.job_id = '${id}'`,
        ),
      )
      .toBe("t");
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "full order");
    // Room again for the phone's own photo below.
    sql(
      `update public.attachments set deleted_at = now(), delete_reason = 'Test' where job_id = '${id}' and file_name like 'more%' and file_name not like 'more3-%'`,
    );
  });
  const second = saved();

  await test.step("the office says there is no bill, so the order may leave", async () => {
    const none = page.getByRole("button", { name: "No invoice for this job" });
    await untilLive(none);
    await none.click();
    const d = page.getByRole("dialog");
    await d.getByRole("textbox", { name: "Reason" }).fill("Free sample");
    await d.getByRole("button", { name: "Mark as no invoice" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });

  await test.step("on the phone of the person it went out with", async () => {
    await page.getByRole("link", { name: "Dispatch", exact: true }).click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect
      .poll(() =>
        sql(
          `select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
        ),
      )
      .toBe("dispatched");
    const field = await contextAs(browser, baseURL!, "demo.field1", phone);
    const fp = await field.newPage();
    await fp.goto(`/field/jobs/${id}`);
    // A file chosen before the page's code runs is lost.
    await untilLive(fp.getByLabel(LABEL, { exact: true }));
    await fp.getByLabel(LABEL, { exact: true }).setInputFiles(png);
    await expect.poll(saved).not.toBe(second);
    for (const width of [320, 360, 390]) await expectNoSidewaysScroll(fp, width, "field job");
    await field.close();
  });
  await ctx.close();
});
