import { spawnSync } from "node:child_process";
import { expect, test, type Page } from "@playwright/test";
import { untilLive } from "./live";
import { DEMO_TENANT, staffIds, storageStateFor } from "./people";

// Milestone M9 in a real browser: the win-back list and the scorecards, signed in for real. Every
// number and every right is tested in full in the database (99_m9_*); here the screens show what it
// sent, at a phone, a tablet and a desktop width. All people and orders are made up.
test.describe.configure({ mode: "serial" });

const WIDTHS = [360, 768, 1280];
const mark = Date.now().toString(36).toUpperCase();
const gone = `Winback ${mark}`;
const PLACE = "d1b00000-0000-4000-8000-000000000001";

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

/** A finished order of a made-up customer, `days` days ago, driven by the first field person. */
function finishedOrder(customer: string, days: number, number: string): void {
  sql(`
    with c as (
      insert into public.customers (tenant_id, name, mobile, preferred_branch_id, created_by)
      select '${DEMO_TENANT}', '${customer}', '+9197' || lpad((abs(hashtext('${customer}')) % 100000000)::text, 8, '0'),
             '${PLACE}', '${staffIds["demo.reception"]}'
      where not exists (select 1 from public.customers where tenant_id = '${DEMO_TENANT}' and name = '${customer}')
      returning id
    ), who as (
      select id from c union all
      select id from public.customers where tenant_id = '${DEMO_TENANT}' and name = '${customer}'
    ), stage as (
      select s.id, s.workspace_id from public.workspace_stages s join public.workspaces w on w.id = s.workspace_id
      where s.tenant_id = '${DEMO_TENANT}' and s.tag = 'completed' and w.is_active
      order by w.sort_order, s.sort_order limit 1
    )
    insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
      stage_id, stage_changed_at, completed_at, completed_by, is_pending_lead, driver_staff_id, first_entry_by, created_by, created_at)
    select '${DEMO_TENANT}', '${PLACE}', stage.workspace_id, '${number}', who.id, 'phone', current_date - ${days}, 'made up',
           stage.id, now() - interval '${days} days', now() - interval '${days} days', '${staffIds["demo.reception"]}', false,
           '${staffIds["demo.field1"]}', '${staffIds["demo.manager"]}', '${staffIds["demo.manager"]}', now() - interval '${days} days'
    from who, stage limit 1`);
}

const orderNumber = (n: number) =>
  `WB-${String((Number.parseInt(mark, 36) + n) % 1_000_000).padStart(6, "0")}`;

async function fits(page: Page, path: string) {
  for (const width of WIDTHS) {
    await page.setViewportSize({ width, height: 900 });
    await page.goto(path);
    const sideways = await page.evaluate(
      () => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    );
    expect(sideways, `sideways scroll on ${path} at ${width}px`).toBe(false);
  }
}

function setLeaderboard(on: boolean) {
  sql(
    `update public.scorecard_settings set is_public_leaderboard = ${on} where tenant_id = '${DEMO_TENANT}'`,
  );
}

test.beforeAll(() => {
  finishedOrder(gone, 61, orderNumber(0));
  finishedOrder(`Recent ${mark}`, 0, orderNumber(1));
  // Made twice, as if the day began twice: the customer is on it once.
  for (let i = 0; i < 2; i += 1)
    sql(
      `delete from app.win_back_runs where tenant_id = '${DEMO_TENANT}'; select app.run_win_back(now())`,
    );
  setLeaderboard(false);
});
test.afterAll(() => {
  setLeaderboard(false);
  // Another test needs the first field person without orders of their own.
  sql(
    `update public.jobs set driver_staff_id = '${staffIds["demo.field2"]}' where tenant_id = '${DEMO_TENANT}' and job_number in ('${orderNumber(0)}', '${orderNumber(1)}')`,
  );
});

test.describe("the win-back list as a manager", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("a customer of 61 days ago is on it once, and one of today is not", async ({ page }) => {
    await page.goto("/follow-ups/win-back");
    await expect(page.getByRole("heading", { name: "Win-back list" })).toBeVisible();
    await expect(page.getByText(gone, { exact: true })).toHaveCount(1);
    await expect(page.getByText(/61 days ago/).first()).toBeVisible();
    await expect(page.getByText(`Recent ${mark}`)).toHaveCount(0);
    await fits(page, "/follow-ups/win-back");
  });

  test("a call that nobody answered moves to Call again, and the customer stays once", async ({
    page,
  }) => {
    await page.goto("/follow-ups/win-back");
    await page.getByRole("link", { name: `Call ${gone}` }).click();
    await page.waitForURL(/\/follow-ups\/[0-9a-f-]{36}$/);
    await expect(page.locator("dd").filter({ hasText: "61 days ago" })).toBeVisible();
    await expect(page.getByRole("button", { name: "Already a customer" })).toHaveCount(0);
    const noAnswer = page.getByRole("button", { name: "No answer" });
    await untilLive(noAnswer);
    await noAnswer.click();
    await page.getByRole("button", { name: "Save call" }).click();
    await expect(page.getByText("Call saved: No answer.")).toBeVisible();
    await page.goto("/follow-ups/win-back?state=again");
    await expect(page.getByText(gone, { exact: true })).toHaveCount(1);
    await page.goto("/follow-ups/win-back?state=new");
    await expect(page.getByText(gone, { exact: true })).toHaveCount(0);
    const call = sql(
      `select f.id from public.follow_up_items f join public.customers c on c.id = f.customer_id where c.name = '${gone}' and f.kind = 'win_back'`,
    );
    await fits(page, `/follow-ups/${call}`);
  });

  test("the manager says who should call, and it is still so after a reload", async ({ page }) => {
    await page.goto("/follow-ups/win-back");
    const choice = page.getByLabel(`Who should call ${gone}`);
    await untilLive(choice);
    const second = await choice.locator("option").nth(1).textContent();
    await choice.selectOption({ index: 1 });
    await expect(page.getByText(`${second} should call ${gone}.`)).toBeVisible();
    await page.reload();
    await expect(page.getByLabel(`Who should call ${gone}`).locator("option:checked")).toHaveText(
      second!,
    );
  });

  test("the settings of both are for the Owner only", async ({ page }) => {
    for (const path of ["/settings/win-back", "/settings/scorecards"]) {
      await page.goto(path);
      await expect(page).not.toHaveURL(new RegExp(`${path}$`));
    }
  });
});

test.describe("the scorecard of a driver on the phone", () => {
  test.use({ storageState: storageStateFor("field"), viewport: { width: 360, height: 740 } });

  test("ratings come after the month, and a number opens its orders", async ({ page }) => {
    await page.goto("/field/scorecard");
    await expect(page.getByRole("heading", { name: "My scorecard" })).toBeVisible();
    await expect(page.getByText("Shown later").first()).toBeVisible();
    await expect(page.getByText("Not enough ratings")).toHaveCount(0);
    await page
      .getByRole("link", { name: "See the orders behind Orders delivered" })
      .first()
      .click();
    await page.waitForURL(/what=delivery/);
    await expect(page.getByRole("link", { name: orderNumber(1) })).toBeVisible();
    await fits(page, page.url());
    await fits(page, "/field/scorecard");
  });

  test("the card of somebody else, and everybody, are not there for a driver", async ({ page }) => {
    for (const path of [`/scorecards?who=${staffIds["demo.field2"]}`, "/scorecards/team"]) {
      await page.goto(path);
      await expect(
        page.getByText(/scorecard/i).filter({ hasText: /Scorecard of|everybody/ }),
      ).toHaveCount(0);
      await expect(page.getByText("Orders delivered")).toHaveCount(0);
    }
  });

  test("the leaderboard answers nothing by its address while it is off, and names when on", async ({
    page,
  }) => {
    for (const path of ["/field/scorecard/leaderboard", "/scorecards/leaderboard"]) {
      await page.goto(path);
      await expect(page.getByRole("heading", { name: "Leaderboard" })).toHaveCount(0);
      await expect(page.getByText("Orders finished")).toHaveCount(0);
    }
    setLeaderboard(true);
    await page.goto("/field/scorecard");
    await page.getByRole("link", { name: "Leaderboard" }).click();
    await expect(page.getByRole("heading", { name: "Leaderboard" })).toBeVisible();
    await expect(page.getByRole("region", { name: "Orders finished" })).toContainText("You");
    await fits(page, "/field/scorecard/leaderboard");
    setLeaderboard(false);
  });
});

test.describe("the scorecards as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("everybody, one person, and the time before", async ({ page }) => {
    await page.goto("/scorecards/team");
    const driver = page.getByRole("link", { name: /Field/ }).first();
    await expect(driver).toBeVisible();
    await fits(page, "/scorecards/team");
    await driver.click();
    await expect(page.getByRole("heading", { name: /^Scorecard of/ })).toBeVisible();
    // The Owner may see ratings, so reads them for this month: fewer than five give no average.
    await page.goto(`/scorecards?who=${staffIds["demo.field1"]}`);
    await expect(page.getByText("Not enough ratings").first()).toBeVisible();
    await fits(page, page.url());
    await page.getByRole("link", { name: "Month before" }).click();
    await expect(page).toHaveURL(/on=\d{4}-\d{2}-01/);
    await expect(page.getByRole("link", { name: "Month after" })).toBeVisible();
  });

  test("both settings save and are still there after a reload", async ({ page }) => {
    await page.goto("/settings/win-back");
    const days = page.getByLabel("Days since the last finished order");
    await untilLive(days);
    await days.fill("45");
    await page.getByRole("button", { name: "Save win-back list" }).click();
    await expect(page.getByRole("button", { name: "Saved" })).toBeVisible();
    await page.reload();
    await expect(days).toHaveValue("45");
    await untilLive(days);
    await days.fill("60");
    await page.getByRole("button", { name: "Save win-back list" }).click();
    await expect(page.getByRole("button", { name: "Saved" })).toBeVisible();
    await fits(page, "/settings/win-back");

    await page.goto("/settings/scorecards");
    const weight = page.getByLabel("Weight of deliveries, in percent");
    await untilLive(weight);
    await weight.fill("70");
    await expect(page.getByText("The rating counts 30%.")).toBeVisible();
    await page.getByRole("button", { name: "Save scorecards" }).click();
    await expect(page.getByRole("button", { name: "Saved" })).toBeVisible();
    await page.reload();
    await expect(weight).toHaveValue("70");
    await untilLive(weight);
    await weight.fill("50");
    await page.getByRole("button", { name: "Save scorecards" }).click();
    await expect(page.getByRole("button", { name: "Saved" })).toBeVisible();
    await fits(page, "/settings/scorecards");
  });

  test("both reports open with their rows", async ({ page }) => {
    await page.goto("/reports/win_back");
    await expect(page.getByText(gone).first()).toBeVisible();
    await page.goto("/reports/scorecard");
    await expect(page.getByRole("heading", { name: "Staff scorecard" }).first()).toBeVisible();
    await expect(page.getByText("Orders delivered").first()).toBeAttached();
    for (const path of ["/reports/win_back", "/reports/scorecard"]) await fits(page, path);
  });
});
