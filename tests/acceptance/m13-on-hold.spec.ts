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

// An order on hold keeps its place, at the desk and on the phone (DL-5948).
test.use({ actionTimeout: 15_000 });

const TENANT = "d1000000-0000-4000-8000-000000000000";
const HOLD = "Waiting for customer";
const stageOf = (id: string) =>
  sql(
    `select s.name from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
  );

test.beforeAll(() => {
  sql(`insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
       select '${TENANT}', '${W.lab}', '${HOLD}', 'on_hold', 'amber', 40
       where not exists (select 1 from public.workspace_stages where workspace_id = '${W.lab}' and tag = 'on_hold')`);
});
test.afterAll(() => {
  sql(
    `update public.workspace_stages set is_hidden = true where workspace_id = '${W.lab}' and name = '${HOLD}'`,
  );
});

test("an order on hold goes back to where it was, at the desk and on the phone", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(150_000);
  sql(
    `update public.workspace_stages set is_hidden = false where workspace_id = '${W.lab}' and name = '${HOLD}'`,
  );
  const desk = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, W.lab, {
    mobile: freshMobile(),
    name: "Hold Example",
    needs: "A visit at home",
  });
  const hold = async () => {
    await page.getByRole("button", { name: "Put on hold" }).click();
    const dialog = page.getByRole("dialog");
    await dialog.getByRole("textbox").fill("Asked to wait for a call");
    await dialog.getByRole("button", { name: "Save" }).click();
    await expect.poll(() => stageOf(id)).toBe(HOLD);
  };

  await test.step("held at Ready, it goes back to Ready with one press", async () => {
    const ready = page.getByRole("button", { name: "Move to Ready" });
    await untilLive(ready);
    await ready.click();
    await expect.poll(() => stageOf(id)).toBe("Ready");
    await hold();
    const back = page.getByRole("button", { name: "Back to Ready" });
    await expect(back).toBeVisible();
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "held order");
    await back.click();
    await expect.poll(() => stageOf(id)).toBe("Ready");
  });

  await test.step("held after it was sent out, the person on the road can go on", async () => {
    await page.getByRole("link", { name: "Dispatch", exact: true }).click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect.poll(() => stageOf(id)).toBe("Dispatched");
    await page.goto(`/jobs/${id}`);
    await untilLive(page.getByRole("button", { name: "Put on hold" }));
    await hold();
    const road = await contextAs(browser, baseURL!, "demo.field1", phone);
    const fp = await road.newPage();
    await fp.goto(`/field/jobs/${id}`);
    const start = fp.getByRole("button", { name: "Start job" });
    await untilLive(start);
    for (const width of [320, 360]) await expectNoSidewaysScroll(fp, width, "held order, phone");
    await start.click();
    await expect.poll(() => stageOf(id)).toBe("Started");
    await road.close();
  });
  await desk.close();
});
