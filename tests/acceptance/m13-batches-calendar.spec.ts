import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, firstEntry, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// Route batches name a later day (DL-5950), and the appointments calendar keeps a booking when its day is
// closed afterwards (DL-5951).
test.use({ actionTimeout: 15_000 });

const TENANT = "d1000000-0000-4000-8000-000000000000";
const BRANCH = "d1b00000-0000-4000-8000-000000000001";

test("a route batch for a later day says so", async ({ browser, baseURL }) => {
  test.setTimeout(90_000);
  const desk = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, W.lab, {
    mobile: freshMobile(),
    name: "Later Example",
    needs: "A visit tomorrow",
  });
  sql(`update public.jobs set requested_on = requested_on + 1 where id = '${id}'`);
  await page.reload();
  const ready = page.getByRole("button", { name: "Move to Ready" });
  await untilLive(ready);
  await ready.click();
  await expect
    .poll(() =>
      sql(
        `select s.name from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
      ),
    )
    .toBe("Ready");
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  await page.goto(`/jobs/batches?branch=${BRANCH}`);
  const batch = page.locator("main .fx-batch").filter({ hasText: number });
  await expect(batch).toHaveCount(1);
  await expect(batch.getByText(/^For /)).toBeVisible();
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "route batches");
  await desk.close();
});

test("a booking stays in the calendar when its day is closed afterwards", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(90_000);
  const desk = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, W.lab, {
    mobile: freshMobile(),
    name: "Booked Example",
    needs: "A booked visit",
  });
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  const day = `((now() at time zone 'Asia/Kolkata')::date + 3)`;
  const before = sql(
    `select is_appointments_on from public.tenant_settings where tenant_id = '${TENANT}'`,
  );
  const settings = sql(
    `select is_slots_on from public.appointment_settings where branch_id = '${BRANCH}' and workspace_id = '${W.lab}'`,
  );
  try {
    sql(`update public.tenant_settings set is_appointments_on = true where tenant_id = '${TENANT}';
         insert into public.appointment_settings (tenant_id, branch_id, workspace_id, is_slots_on)
           values ('${TENANT}', '${BRANCH}', '${W.lab}', true)
           on conflict (tenant_id, branch_id, workspace_id) do update set is_slots_on = true;
         insert into public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at, slot_ends_at, job_id)
           values ('${TENANT}', '${BRANCH}', '${W.lab}', (${day} + time '11:00') at time zone 'Asia/Kolkata',
                   (${day} + time '12:00') at time zone 'Asia/Kolkata', '${id}');
         insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name)
           values ('${TENANT}', '${BRANCH}', ${day}, 'Example holiday')`);
    await page.goto("/appointments");
    await page.locator("main select").first().selectOption(`${BRANCH}|${W.lab}`);
    const slot = page.locator("main .bk-cal__slot").filter({ hasText: number });
    await expect(slot).toContainText("Outside the opening hours");
    for (const width of [360, 768, 1280])
      await expectNoSidewaysScroll(page, width, "appointments calendar");
  } finally {
    sql(`delete from public.branch_holidays where branch_id = '${BRANCH}' and name = 'Example holiday';
         update public.appointment_slots set released_at = now() where job_id = '${id}' and released_at is null;
         update public.appointment_settings set is_slots_on = ${settings === "t"} where branch_id = '${BRANCH}' and workspace_id = '${W.lab}';
         update public.tenant_settings set is_appointments_on = ${before === "t"} where tenant_id = '${TENANT}'`);
  }
  await desk.close();
});
