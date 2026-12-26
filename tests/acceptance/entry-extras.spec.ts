import { expect, test } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, freshMobile, sql, W } from "./helpers";

// A new entry carries the workspace's own details, photos and a time slot, and shows the open orders
// of a known mobile (DL-5918). The workspace is made here with one detail of the common kinds and
// time slots on, so nothing else in the demo company changes.
test.use({ actionTimeout: 15_000 });

const LABEL = `Entry ${Date.now()}`;
const png = {
  name: "front.png",
  mimeType: "image/png",
  buffer: Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
    "base64",
  ),
};
let workspace = "";
let appointmentsWereOn = "f";
// A Wednesday inside the 14 days an entry may be for, with the location open that day.
const day = new Date(Date.now() + 2 * 86_400_000);
while (day.getUTCDay() !== 3) day.setUTCDate(day.getUTCDate() + 1);
const isoDay = day.toISOString().slice(0, 10);

test.beforeAll(() => {
  const letter = () => String.fromCharCode(65 + Math.floor(Math.random() * 26));
  workspace = sql(
    `insert into public.workspaces (tenant_id, display_name, workspace_type, job_number_prefix, sort_order)
     select tenant_id, 'Service of ${LABEL}', 'service', 'R${letter()}${letter()}${letter()}', 81 from public.workspaces where id = '${W.pharmacy}'
     returning id`,
  );
  sql(
    `insert into public.branch_workspaces (tenant_id, branch_id, workspace_id, is_enabled)
     select tenant_id, branch_id, '${workspace}', true from public.branch_workspaces
     where workspace_id = '${W.pharmacy}' and is_enabled
     on conflict (branch_id, workspace_id) do update set is_enabled = true`,
  );
  sql(
    `insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, options, sort_order)
     select w.tenant_id, w.id, f.label, f.kind, f.options, f.n
     from public.workspaces w, (values ('Floor', 'text', null::text[], 1), ('Weight', 'number', null, 2),
                                       ('Lift', 'toggle', null, 3), ('Size', 'dropdown', array['Small', 'Large'], 4),
                                       ('Meter photo', 'photo', null, 5)) f(label, kind, options, n)
     where w.id = '${workspace}'`,
  );
  sql(
    `insert into public.appointment_settings (tenant_id, branch_id, workspace_id, is_slots_on, slot_minutes, jobs_per_slot)
     select tenant_id, branch_id, workspace_id, true, 60, 1 from public.branch_workspaces where workspace_id = '${workspace}'
     on conflict (tenant_id, branch_id, workspace_id) do update set is_slots_on = true, slot_minutes = 60, jobs_per_slot = 1`,
  );
  const tenant = `(select tenant_id from public.workspaces where id = '${workspace}')`;
  appointmentsWereOn = sql(
    `select is_appointments_on from public.tenant_settings where tenant_id = ${tenant}`,
  );
  sql(`update public.tenant_settings set is_appointments_on = true where tenant_id = ${tenant}`);
});
test.afterAll(() => {
  sql(
    `update public.tenant_settings set is_appointments_on = ${appointmentsWereOn === "t"} where tenant_id = (select tenant_id from public.workspaces where id = '${workspace}')`,
  );
  sql(`update public.workspaces set is_active = false where id = '${workspace}'`);
});

test("details, photos and a slot are saved with the entry; the next entry sees the open order", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const mobile = freshMobile();
  const start = async () => {
    await page.goto(`/jobs/new?w=${workspace}`);
    await page.waitForLoadState("networkidle");
    await page.getByRole("switch", { name: "At the customer's home" }).click();
    await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(mobile);
  };
  await start();
  await page.getByRole("textbox", { name: "Name", exact: true }).fill("Entry Example");
  await page.getByRole("textbox", { name: "What is needed" }).fill("Service the pump");
  await page.getByLabel(/^Requested for/).fill(isoDay);
  await page.getByLabel("Floor", { exact: true }).fill("3rd");
  await page.getByLabel("Weight", { exact: true }).fill("12.5");
  await page.getByRole("switch", { name: "Lift" }).click();
  await page.getByLabel("Size", { exact: true }).selectOption("Large");
  await page
    .getByLabel("Meter photo", { exact: true })
    .setInputFiles({ ...png, name: "meter.png" });
  await page
    .getByLabel("Photos", { exact: true })
    .setInputFiles([png, { ...png, name: `side-${"long".repeat(30)}.png` }]);
  await expect(page.getByRole("button", { name: /^Take off/ })).toHaveCount(3);
  const slot = page.getByRole("group", { name: "Time slot" }).getByRole("button").first();
  await slot.click();
  await expect(slot).toHaveAttribute("aria-pressed", "true");
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "new entry");
  await page.getByRole("button", { name: "Save entry" }).click();
  await page.waitForURL(/\/jobs\/[0-9a-f-]{36}\?/);
  expect(page.url()).not.toContain("missed");
  const id = /\/jobs\/([0-9a-f-]{36})/.exec(page.url())![1]!;
  expect(
    sql(
      `select string_agg(f.label || '=' || coalesce(v.value_text, v.value_number::float::text, v.value_bool::text, 'photo'), ',' order by f.sort_order)
       from public.job_custom_values v join public.workspace_custom_fields f on f.id = v.field_id where v.job_id = '${id}'`,
    ),
  ).toBe("Floor=3rd,Weight=12.5,Lift=true,Size=Large,Meter photo=photo");
  expect(
    sql(
      `select count(*) from public.attachments a join storage.objects o on o.name = a.storage_path where a.job_id = '${id}' and a.deleted_at is null`,
    ),
  ).toBe("3");
  expect(
    sql(
      `select count(*) || ' ' || (j.requested_on = '${isoDay}') from public.appointment_slots s join public.jobs j on j.id = s.job_id where j.id = '${id}' and s.released_at is null group by j.requested_on`,
    ),
  ).toBe("1 true");

  await start();
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  const link = page.getByRole("link", { name: number });
  await expect(link).toBeVisible();
  await expect(link).toHaveAttribute("target", "_blank");
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "known mobile");
  await page.setViewportSize({ width: 360, height: 800 });
  await ctx.close();
});
