import { spawnSync } from "node:child_process";
import { expect, test, type Page } from "@playwright/test";
import { untilLive } from "./live";
import { DEMO_TENANT, staffIds, storageStateFor } from "./people";

// Milestone M9, the next-step helper, in a real browser: the Owner writes a suggestion, it comes up
// on a finished order, it can be closed unless an answer is asked for, and the recurring order it
// suggests opens filled in. Every right and rule is tested in full in the database
// (99_m9_next_steps). All people and orders are made up.
test.describe.configure({ mode: "serial" });

const WIDTHS = [360, 768, 1280];
const mark = Date.now().toString(36).toUpperCase();
const PLACE = "d1b00000-0000-4000-8000-000000000001";
const SAY = `Offer it every month ${mark}`;

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

// The last workspace of the location, so that no other test meets the suggestion on its orders.
const place = { id: "", name: "" };

/** An order finished just now, of a made-up customer with an address, driven by a field person. */
function finishedOrder(customer: string, n: number): string {
  return sql(`
    with c as (
      insert into public.customers (tenant_id, name, mobile, preferred_branch_id, created_by)
      values ('${DEMO_TENANT}', '${customer}', '+9196' || lpad((abs(hashtext('${customer}')) % 100000000)::text, 8, '0'),
              '${PLACE}', '${staffIds["demo.reception"]}')
      returning id
    ), stage as (
      select s.id from public.workspace_stages s
      where s.tenant_id = '${DEMO_TENANT}' and s.workspace_id = '${place.id}' and s.tag = 'completed'
      order by s.sort_order limit 1
    )
    insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
      stage_id, stage_changed_at, completed_at, completed_by, is_pending_lead, driver_staff_id, first_entry_by, created_by, created_at)
    select '${DEMO_TENANT}', '${PLACE}', '${place.id}', '${orderNumber(n)}', c.id, 'phone', current_date, 'Ten boxes ${mark}',
           stage.id, now(), now(), '${staffIds["demo.reception"]}', false,
           '${staffIds["demo.field1"]}', '${staffIds["demo.manager"]}', '${staffIds["demo.manager"]}', now()
    from c, stage returning id`);
}
const orderNumber = (n: number) =>
  `NS-${String((Number.parseInt(mark, 36) + n) % 1_000_000).padStart(6, "0")}`;
const answerOf = (job: string) =>
  sql(
    `select concat_ws(' ', answer, declined_reason, made_plan_id is not null) from public.next_step_answers where job_id = '${job}'`,
  );

async function sideways(page: Page): Promise<boolean> {
  return page.evaluate(
    () => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
  );
}
async function fits(page: Page, path: string) {
  for (const width of WIDTHS) {
    await page.setViewportSize({ width, height: 900 });
    await page.goto(path);
    expect(await sideways(page), `sideways scroll on ${path} at ${width}px`).toBe(false);
  }
}

const jobs: string[] = [];
test.beforeAll(() => {
  const [id, name] = sql(
    `select w.id || '|' || w.display_name from public.workspaces w join public.branch_workspaces b on b.workspace_id = w.id
     where w.tenant_id = '${DEMO_TENANT}' and w.is_active and b.branch_id = '${PLACE}' and b.is_enabled
     order by w.sort_order desc, w.display_name desc limit 1`,
  ).split("|");
  place.id = id!;
  place.name = name!;
});
test.afterAll(() => {
  sql(
    `update public.next_step_rules set is_active = false where tenant_id = '${DEMO_TENANT}' and suggestion_text = '${SAY}'`,
  );
  sql(`update public.workspaces set is_next_step_compulsory = false where id = '${place.id}'`);
  sql(
    `update public.jobs set driver_staff_id = '${staffIds["demo.field2"]}' where tenant_id = '${DEMO_TENANT}' and needs_text = 'Ten boxes ${mark}' and driver_staff_id is not null`,
  );
});

test.describe("as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("writes a suggestion, and it is still there after a reload", async ({ page }) => {
    await page.goto("/settings/next-steps");
    const here = page.getByRole("region", { name: place.name });
    const add = here.getByRole("button", { name: "Add a suggestion" });
    await untilLive(add);
    await add.click();
    const form = page.getByRole("dialog");
    await form.getByLabel(/^Name/).fill(`Monthly ${mark}`);
    await form.getByLabel(/^What to suggest/).fill(SAY);
    await form.getByLabel(/^Button/).selectOption({ label: "Start a recurring order" });
    for (const width of WIDTHS) {
      await page.setViewportSize({ width, height: 900 });
      expect(await sideways(page), `the form at ${width}px`).toBe(false);
    }
    await form.getByRole("button", { name: "Save" }).click();
    await expect(form).toHaveCount(0);
    await page.reload();
    await expect(here.getByText(SAY)).toBeVisible();
    await fits(page, "/settings/next-steps");
    for (let n = 0; n < 5; n += 1) jobs.push(finishedOrder(`Step ${mark} ${n}`, n));
  });
});

test.describe("as a manager", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("the rules are for the Owner only", async ({ page }) => {
    await page.goto("/settings/next-steps");
    await expect(page).not.toHaveURL(/next-steps$/);
  });

  test("the suggestion comes up, can be closed, and waits on the page", async ({ page }) => {
    await page.goto(`/jobs/${jobs[0]}`);
    const box = page.getByRole("dialog").filter({ hasText: "Next step" });
    await expect(box.getByText(SAY)).toBeVisible();
    for (const width of WIDTHS) {
      await page.setViewportSize({ width, height: 900 });
      expect(await sideways(page), `the suggestion at ${width}px`).toBe(false);
      await expect(box.getByRole("button", { name: "The customer said no" })).toBeInViewport();
    }
    await box.getByRole("button", { name: "Answer later" }).click();
    await expect(box).toHaveCount(0);
    await page.reload();
    await expect(page.getByText(`Suggested now: ${SAY}`)).toBeVisible();
    await expect(box).toHaveCount(0);
    expect(answerOf(jobs[0]!)).toBe("");
  });

  test("Create recurring order opens the form filled in, and saving it answers", async ({
    page,
  }) => {
    await page.goto(`/jobs/${jobs[1]}`);
    await page.getByRole("dialog").getByRole("link", { name: "Create recurring order" }).click();
    await page.waitForURL(/\/recurring\/new/);
    await expect(page.getByText(`Step ${mark} 1 ·`)).toBeVisible();
    await expect(page.getByLabel(/^Workspace/).locator("option:checked")).toHaveText(place.name);
    await expect(page.getByLabel(/^What is needed|^What they need/).first()).toHaveValue(
      `Ten boxes ${mark}`,
    );
    const reminder = page.getByRole("button", { name: "Reminder call" }).first();
    await untilLive(reminder);
    await reminder.click();
    await page.getByRole("button", { name: /^Save/ }).click();
    await page.waitForURL(/\/recurring\/[0-9a-f-]{36}$/);
    expect(answerOf(jobs[1]!)).toBe("done t");
    await page.goto(`/jobs/${jobs[1]}`);
    await expect(page.getByText(SAY)).toHaveCount(0);
  });

  test("a no needs its reason and joins the customers who said no", async ({ page }) => {
    await page.goto(`/jobs/${jobs[2]}`);
    const box = page.getByRole("dialog").filter({ hasText: "Next step" });
    await box.getByRole("button", { name: "The customer said no" }).click();
    await box.getByRole("button", { name: "Save" }).click();
    await expect(box.getByText("Choose why the customer said no.")).toBeVisible();
    await box.getByLabel(/^Why/).selectOption({ label: "Price" });
    await box.getByRole("button", { name: "Save" }).click();
    await expect(box).toHaveCount(0);
    expect(answerOf(jobs[2]!)).toBe("customer_declined price f");
    await page.goto("/recurring?tab=declined");
    const list = page.getByRole("region", { name: "Said no when it was suggested" });
    await expect(list.getByText(`Step ${mark} 2`)).toBeVisible();
    await fits(page, "/recurring?tab=declined");
  });
});

test.describe("where an answer is needed", () => {
  test.beforeAll(() => {
    sql(`update public.workspaces set is_next_step_compulsory = true where id = '${place.id}'`);
  });

  test.describe("the desk", () => {
    test.use({ storageState: storageStateFor("staff") });
    test("can't close it, but is free while the network is away", async ({ page, context }) => {
      await page.goto(`/jobs/${jobs[3]}`);
      const box = page.getByRole("dialog").filter({ hasText: "Next step" });
      await expect(box.getByText("An answer is needed here.")).toBeVisible();
      await page.keyboard.press("Escape");
      await expect(box).toBeVisible();
      await expect(box.getByRole("button", { name: "Answer later" })).toHaveCount(0);
      await context.setOffline(true);
      await expect(box.getByRole("button", { name: "Answer later" })).toBeVisible();
      await context.setOffline(false);
      await box.getByRole("button", { name: "Not now" }).click();
      await expect(box).toHaveCount(0);
      expect(answerOf(jobs[3]!)).toBe("not_now f");
      await page.reload();
      await expect(page.getByText(SAY)).toHaveCount(0);
    });
  });

  test.describe("the person at the door", () => {
    test.use({ storageState: storageStateFor("field"), viewport: { width: 360, height: 740 } });
    test("always can, and leaves it to the office", async ({ page }) => {
      await page.goto(`/field/jobs/${jobs[4]}`);
      const box = page.getByRole("dialog").filter({ hasText: "Next step" });
      await expect(box.getByText(SAY)).toBeVisible();
      await expect(box.getByRole("link")).toHaveCount(0);
      expect(await sideways(page)).toBe(false);
      await box.getByRole("button", { name: "Leave it to the office" }).click();
      await expect(box).toHaveCount(0);
      expect(answerOf(jobs[4]!)).toBe("");
    });
  });
});
