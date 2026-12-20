import { expect, test, type Locator } from "@playwright/test";
import { contextAs, sql } from "./helpers";

// Phase 2 step 2: branch hours and holidays (Phase 2 section 3). The branch manager changes the
// week and the holiday list on the branch detail page; the database saves it through the server
// door; first entry then warns (never blocks) on a closed day. Everything changed is put back.

const BRANCH = "d1b00000-0000-4000-8000-000000000001";

// A click that lands before the page's scripts have loaded is lost, and Save would then store the
// week unchanged (DL-3380). Click until the switch really shows the wanted state; it never clicks
// a switch that already shows it, so it cannot flip it back.
async function setSwitch(toggle: Locator, on: boolean) {
  const want = on ? "true" : "false";
  await expect(async () => {
    if ((await toggle.getAttribute("aria-checked")) !== want) await toggle.click();
    await expect(toggle).toHaveAttribute("aria-checked", want, { timeout: 1000 });
  }).toPass({ timeout: 10_000 });
}

test.describe("Phase 2 section 3: branch hours and holidays", () => {
  test("the branch manager opens Sunday, adds and removes a holiday", async ({
    browser,
    baseURL,
  }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.manager");
    const page = await ctx.newPage();
    await page.goto(`/branches/${BRANCH}`);
    await expect(page.getByRole("heading", { name: "Opening hours" })).toBeVisible();

    const sunday = page.getByRole("switch", { name: /Sunday/ });
    await expect(sunday).toHaveAttribute("aria-checked", "false");
    await setSwitch(sunday, true);
    await page.getByRole("button", { name: "Save hours" }).click();
    await expect(page.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
    expect(
      sql(`select is_open from public.branch_hours where branch_id = '${BRANCH}' and weekday = 7`),
    ).toBe("t");

    // Put Sunday back as it was.
    await setSwitch(page.getByRole("switch", { name: /Sunday/ }), false);
    await page.getByRole("button", { name: "Save hours" }).click();
    await expect(page.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
    expect(
      sql(`select is_open from public.branch_hours where branch_id = '${BRANCH}' and weekday = 7`),
    ).toBe("f");

    const day = sql(
      `select (app.tenant_today(tenant_id) + 40)::text from public.branches where id = '${BRANCH}'`,
    );
    await page.getByLabel(/^Date/).fill(day);
    await page.getByLabel(/^Name/).fill("Acceptance holiday");
    await page.getByRole("button", { name: "Add holiday" }).click();
    await expect(page.getByText("Holiday added.")).toBeVisible();
    await expect(page.getByText("Acceptance holiday")).toBeVisible();
    await page
      .getByRole("listitem")
      .filter({ hasText: "Acceptance holiday" })
      .getByRole("button", { name: "Remove" })
      .click();
    await expect(page.getByText("Holiday removed.")).toBeVisible();
    await expect(page.getByText("Acceptance holiday")).toHaveCount(0);
    expect(
      sql(
        `select count(*) from public.activity_log where action = 'access.branch_holiday.removed' and branch_id = '${BRANCH}'`,
      ),
    ).not.toBe("0");
    await ctx.close();
  });

  test("a receptionist sees no hours editor", async ({ browser, baseURL }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.reception");
    const page = await ctx.newPage();
    await page.goto(`/branches/${BRANCH}`);
    await expect(page.getByRole("heading", { name: "Opening hours" })).toHaveCount(0);
    await ctx.close();
  });
  test("first entry warns, without blocking, when the requested day is a Sunday", async ({
    browser,
    baseURL,
  }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.owner");
    const page = await ctx.newPage();
    await page.goto("/jobs/new");
    // The next Sunday in the company's time zone (Sunday is closed by default, section 3.1).
    const sunday = sql(
      `select (d + ((7 - extract(isodow from d)::int) % 7))::text from (select app.tenant_today('d1000000-0000-4000-8000-000000000000') as d) x`,
    );
    const monday = sql(`select ('${sunday}'::date + 1)::text`);
    const field = page.getByLabel(/^Requested for/);
    // A date typed before the page has finished starting up is lost (the same race as the bell in
    // owner-flow): type it again until the warning shows. The box is cleared first, because the
    // page keeps the early date as its own and would ignore the same date typed again (seen with
    // the loading screens, DL-2830). The check itself is unchanged.
    await expect(async () => {
      await field.fill("");
      await field.fill(sunday);
      await expect(
        page.getByText("The branch is closed on Sundays. You can still save the request."),
      ).toBeVisible({ timeout: 1000 });
    }).toPass({ timeout: 10_000 });
    await field.fill(monday);
    await expect(page.getByText(/The branch is closed on/)).toHaveCount(0);
    await ctx.close();
  });
});
