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

test.afterAll(() => {
  sql(`update public.workspace_custom_fields set is_active = false where label = '${LABEL}'`);
});

test("a photo detail is filled at the desk, then replaced on the phone", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  // Asked for before a stage no order moves to, so orders of the other tests are never stopped.
  sql(
    `insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, required_before_stage_id, sort_order)
     select w.tenant_id, w.id, '${LABEL}', 'photo', s.id, 50
     from public.workspaces w join public.workspace_stages s on s.workspace_id = w.id and s.tag = 'cancelled'
     where w.id = '${W.pharmacy}' limit 1`,
  );
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const { id } = await firstEntry(page, W.pharmacy, {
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

  await page.getByRole("button", { name: "Accept order" }).click();
  await page.getByRole("switch", { name: "Prescription received" }).click();
  const box = page.locator(".jobs-field", { hasText: LABEL });

  await test.step("at the desk", async () => {
    await expect(box).toContainText("No photo yet");
    await page.getByLabel(LABEL).setInputFiles(png);
    await expect(box).toContainText("Photo added");
    expect(saved()).toContain("image/png");
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "order page");
  });
  const first = saved();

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
    await fp.getByLabel(LABEL).setInputFiles(png);
    await expect.poll(saved).not.toBe(first);
    for (const width of [320, 360, 390]) await expectNoSidewaysScroll(fp, width, "field job");
    await field.close();
  });
  await ctx.close();
});
