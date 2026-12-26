import { expect, test } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, sql, W } from "./helpers";
import { DEMO_TENANT, staffIds } from "../e2e/people";
import { untilLive } from "../e2e/live";

// The morning briefing (M6, DL-6010): the card on Today, the page, the lists behind its numbers,
// the alert, and the Owner's switch. The switch is last, because it is the whole company's.
test.describe.configure({ mode: "serial" });

const NORTH = "d1b00000-0000-4000-8000-000000000001";
const day = (back: number) => sql(`select (app.tenant_today('${DEMO_TENANT}') - ${back})::text`);

test.beforeAll(() => {
  // One order finished yesterday, and money nine days ago that nobody closed. Placed directly: the
  // product writes the time of finishing and the business day itself.
  sql(`begin; set local session_replication_role = replica;
    insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by, created_at, completed_at, completed_by)
    select 'd1e0a700-0000-4000-8000-000000000001', '${DEMO_TENANT}', '${NORTH}', '${W.pharmacy}', 'PD-987001',
           'd1d00000-0000-4000-8000-000000000001', 'phone', app.tenant_today('${DEMO_TENANT}') - 1, 'Briefing test',
           (select id from public.workspace_stages where workspace_id = '${W.pharmacy}' and tag = 'completed' limit 1), '${staffIds["demo.reception"]}', '${staffIds["demo.reception"]}',
           now() - interval '2 days', ((app.tenant_today('${DEMO_TENANT}') - 1)::text || ' 12:00')::timestamp at time zone 'Asia/Kolkata', '${staffIds["demo.reception"]}'
    on conflict (id) do nothing;
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
    select '${DEMO_TENANT}', '${NORTH}', 'd1e0a700-0000-4000-8000-000000000001', 'd1e0a700-0000-4000-8000-000000000001', 'final', m.id, false, 10, '${staffIds["demo.reception"]}', true,
           app.tenant_today('${DEMO_TENANT}') - 9, gen_random_uuid(), '${staffIds["demo.reception"]}'
    from (select id from public.payment_modes where tenant_id = '${DEMO_TENANT}' and not is_cash_like limit 1) m;
    commit;`);
});

for (const [who, width] of [
  ["demo.manager", 360],
  ["demo.manager", 768],
  ["demo.owner", 1280],
] as const) {
  test(`${who} reads the briefing at ${width}px and opens the lists behind it`, async ({
    browser,
    baseURL,
  }) => {
    test.setTimeout(90_000);
    const ctx = await contextAs(browser, baseURL!, who, { viewport: { width, height: 900 } });
    const page = await ctx.newPage();
    const errors: string[] = [];
    page.on("pageerror", (e) => errors.push(e.message));

    await page.goto("/");
    await expect(page.getByRole("heading", { name: "Morning briefing" })).toBeVisible();
    await page.getByRole("link", { name: "Open briefing" }).click();
    await expect(page).toHaveURL(/\/briefing\?day=/);
    await expect(page.getByRole("heading", { name: "Days not closed" })).toBeVisible();
    await expectNoSidewaysScroll(page, width, "/briefing");

    // The number and its list.
    const place = page.locator("section.hd-card").filter({
      has: page.getByRole("heading", {
        level: 3,
        name: sql(`select name from public.branches where id = '${NORTH}'`),
        exact: true,
      }),
    });
    const finished = place.getByRole("link", { name: /Orders finished/ });
    const count = Number((await finished.locator("b").textContent())!.replace(/\D/g, ""));
    expect(count).toBeGreaterThan(0);
    await finished.click();
    await expect(page.getByRole("heading", { name: "Every finished order" })).toBeVisible();
    await expect(page.getByText("PD-987001").first()).toBeVisible();
    await expectNoSidewaysScroll(page, width, "/reports/jobs_completed");
    await page.goBack();

    // The day that nobody closed opens its own close.
    await page.locator(`a.brief-button[href="/money/close?branch=${NORTH}&day=${day(9)}"]`).click();
    await expect(page).toHaveURL(new RegExp(`/money/close\\?branch=${NORTH}&day=${day(9)}`));
    await expect(page.getByLabel("Day", { exact: true })).toHaveValue(day(9));

    // An earlier morning says its date, not "yesterday".
    await page.goto(`/briefing?day=${day(3)}`);
    await expect(page.getByRole("link", { name: "Next day" })).toBeVisible();
    await expect(page.getByText(/^Yesterday, /)).toHaveCount(0);
    expect(errors).toEqual([]);
    await ctx.close();
  });
}

test("someone who manages no location has no card and no briefing", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception");
  const page = await ctx.newPage();
  await page.goto("/");
  await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
  await expect(page.getByRole("link", { name: "Open briefing" })).toHaveCount(0);
  await page.goto("/briefing");
  await expect(page.getByText(/There is no briefing here for you/)).toBeVisible();
  await ctx.close();
});

test("the alert says the counts and opens the briefing", async ({ browser, baseURL }) => {
  // Tomorrow's, so it does not meet the one of the real minute job; only the manager keeps it.
  sql(`begin;
    select app.run_morning_briefings(((app.tenant_today('${DEMO_TENANT}') + 1)::text || ' 08:00')::timestamp at time zone 'Asia/Kolkata');
    delete from public.notifications where event_key = 'insights.morning_briefing' and recipient_staff_id <> '${staffIds["demo.manager"]}';
    delete from app.briefing_days where day = app.tenant_today('${DEMO_TENANT}') + 1;
    commit;`);
  const ctx = await contextAs(browser, baseURL!, "demo.manager");
  const page = await ctx.newPage();
  await page.goto("/money/close");
  const bell = page.getByRole("button", { name: /^Notifications/ });
  await untilLive(bell);
  await bell.click();
  await expect(
    page.getByText(/Morning briefing, .*Day not closed: .* planned/).first(),
  ).toBeVisible();
  await ctx.close();
});

test("the Owner sets the time and switches it off; the card goes and the page stays", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner");
  const page = await ctx.newPage();
  const save = page.getByRole("button", { name: "Save briefing" });
  try {
    await page.goto("/settings/notifications");
    await untilLive(save);
    await page.getByLabel("Time", { exact: true }).fill("2 pm");
    await expect(page.getByText("Choose a time between 4:00 AM and 11:59 AM.")).toBeVisible();
    await expect(save).toBeDisabled();
    await page.getByLabel("Time", { exact: true }).fill("7:30 am");
    await page.getByRole("switch", { name: /Send the morning briefing/ }).click();
    await save.click();
    await expect
      .poll(() =>
        sql(
          `select is_morning_briefing_on || ' ' || morning_briefing_at from public.tenant_settings where tenant_id = '${DEMO_TENANT}'`,
        ),
      )
      .toBe("false 07:30:00");
    await page.goto("/");
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(page.getByRole("link", { name: "Open briefing" })).toHaveCount(0);
    await page.goto("/briefing");
    await expect(page.getByRole("heading", { name: "Days not closed" })).toBeVisible();
  } finally {
    sql(
      `update public.tenant_settings set is_morning_briefing_on = true, morning_briefing_at = '08:00' where tenant_id = '${DEMO_TENANT}'`,
    );
    await ctx.close();
  }
});
