import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, fillAddress, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// A trip goes out as one (DL-5910..5912): two orders of one entry, one dispatch, one page. An order
// that may not leave yet holds the trip and is named, with a way to it.
test.use({ actionTimeout: 15_000 });

const out = (trip: string) =>
  Number(
    sql(
      `select count(*) from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.trip_id = '${trip}' and s.tag = 'dispatched'`,
    ),
  );

test("one dispatch sends every order of the trip, or names the one that cannot leave", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await page.waitForLoadState("networkidle");
  const lab = page.getByRole("switch", { name: "Lab sample collection" });
  await lab.click();
  await expect(lab).toHaveAttribute("aria-checked", "true");
  await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(freshMobile());
  await page.getByRole("textbox", { name: "Name", exact: true }).fill("Trip Example");
  await fillAddress(page, "14 Acceptance Street");
  await page.getByRole("button", { name: "Typed address only" }).click();
  await page.getByRole("textbox", { name: "What is needed" }).fill("One box and one visit");
  await page.getByRole("button", { name: "Save entry" }).click();
  await page.getByRole("button", { name: "Continue", exact: true }).click({ timeout: 10_000 });
  await page.waitForURL(/\/jobs\/[0-9a-f-]{36}/);
  const opened = /\/jobs\/([0-9a-f-]{36})/.exec(page.url())![1]!;
  const trip = sql(`select trip_id from public.jobs where id = '${opened}'`);
  const orders = sql(
    `select string_agg(id || ' ' || job_number, ',' order by job_number) from public.jobs where trip_id = '${trip}'`,
  )
    .split(",")
    .map((x) => x.split(" ") as [string, string]);
  expect(orders).toHaveLength(2);
  const pharmacy = orders.find(([, n]) => n.startsWith("PD-"))!;
  const visit = orders.find(([, n]) => !n.startsWith("PD-"))!;
  for (const [id] of orders) {
    await page.goto(`/jobs/${id}`);
    const accept = page.getByRole("button", { name: "Accept order" });
    if (sql(`select is_pending_lead from public.jobs where id = '${id}'`) === "t") {
      await accept.click();
      await expect(accept).toHaveCount(0);
    }
  }

  await test.step("the order page leads to the trip", async () => {
    await page.getByRole("link", { name: "Open the trip" }).click();
    await expect(page.getByTestId("trip-orders").getByRole("listitem")).toHaveCount(2);
    await expect(page.getByText("Details to fill")).toBeVisible();
    await expect(page.getByText("Total for the trip")).toBeVisible();
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "trip");
  });

  await test.step("an order that cannot leave is named and nothing goes", async () => {
    await page.goto(`/jobs/${visit[0]}/dispatch`);
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    const alert = page.getByRole("alert").filter({ hasText: `${pharmacy[1]} cannot leave yet` });
    await expect(alert).toBeVisible();
    expect(out(trip)).toBe(0);
    await alert.getByRole("link", { name: `Open ${pharmacy[1]}` }).click();
    const detail = page.getByRole("switch", { name: "Prescription received" });
    await detail.click();
    await expect(detail).toHaveAttribute("aria-checked", "true");
  });

  await test.step("a delivery without its bill holds the trip too, until the office says there is none", async () => {
    await page.goto(`/jobs/${visit[0]}/dispatch`);
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    const alert = page.getByRole("alert").filter({ hasText: `${pharmacy[1]} cannot leave yet` });
    await expect(alert).toContainText("The bill for this order is not entered yet");
    expect(out(trip)).toBe(0);
    await alert.getByRole("link", { name: `Open ${pharmacy[1]}` }).click();
    const none = page.getByRole("button", { name: "No invoice for this job" });
    await untilLive(none);
    await none.click();
    const reason = page.getByRole("dialog");
    await reason.getByRole("textbox", { name: "Reason" }).fill("Free sample");
    await reason.getByRole("button", { name: "Mark as no invoice" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });

  await test.step("then one dispatch sends both", async () => {
    await page.goto(`/jobs/trip/${trip}`);
    await page.getByRole("link", { name: "Dispatch the trip" }).click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect.poll(() => out(trip)).toBe(2);
    await page.goto(`/jobs/trip/${trip}`);
    await expect(page.getByText("Demo Field One")).toHaveCount(2);
    await expect(page.getByRole("link", { name: "Dispatch the trip" })).toHaveCount(0);
  });
  await ctx.close();
});
