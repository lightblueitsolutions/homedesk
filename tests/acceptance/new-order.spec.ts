import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, firstEntry, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// The New entry form's own errors, and the waiting-order alert after Dismiss (DL-5404, DL-5405).
test.use({ actionTimeout: 15_000 });

test("every required box of a new entry shows its own error", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  await page.getByRole("button", { name: "Save entry" }).click();
  for (const text of [
    "Type the customer's mobile number.",
    "Type the customer's name.",
    /^Choose how the location came: Google Maps link, .*Will send on WhatsApp or Typed address only\.$/,
    "Write what is needed.",
  ])
    await expect(page.getByText(text)).toBeVisible();
  const mobile = page.getByRole("textbox", { name: "Mobile", exact: true });
  await expect(mobile).toBeFocused();
  await expect(mobile).toBeInViewport();
  await mobile.fill("98470");
  await expect(page.getByText("Type a complete mobile number.")).toBeVisible();
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "new entry");
  await expect(page).toHaveURL(/\/jobs\/new/);
  await ctx.close();
});

test("the waiting-order alert stays away after Dismiss, and the count stays", async ({
  browser,
  baseURL,
}) => {
  const owner = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const entry = await owner.newPage();
  // Someone else enters it, so the manager is told.
  const { id } = await firstEntry(entry, W.pharmacy, {
    mobile: freshMobile(),
    name: "Alert Customer",
    needs: "One box",
  });
  await owner.close();
  const ctx = await contextAs(browser, baseURL!, "demo.manager", {
    viewport: { width: 1280, height: 900 },
  });
  // The number on the bell is every unread notice of the manager. Tests that run beside this one accept
  // their orders, which rightly lowers it, so what must stay is this order's own notice, and the
  // number must be the true one, not simply as high as before.
  const manager = "(select id from public.staff_profiles where username = 'demo.manager')";
  const unread = (more = "") =>
    sql(
      `select count(*) from public.notifications where recipient_staff_id = ${manager} and read_at is null ${more}`,
    );
  const own = () => unread(`and record_type = 'jobs' and record_id = '${id}'`);
  const page = await ctx.newPage();
  const alert = page.locator(".msg-alert");
  const count = page.locator(".msg-bell__count");
  await page.goto("/customers");
  await expect(alert).toBeVisible();
  expect(own()).toBe("1");
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "alert");
  await untilLive(alert.getByRole("button", { name: "Dismiss" }));
  // Tests that run beside this one enter orders too, and a new order rightly brings a new alert. So the
  // number of the order on screen is read first: that one must not come back.
  const order = (await alert.textContent())!.match(/[A-Z]{2,}-\d+/)![0];
  const dismissed = alert.filter({ hasText: order });
  await alert.getByRole("button", { name: "Dismiss" }).click();
  await expect(dismissed).toHaveCount(0);
  await expect(async () => {
    await page.goto("/customers");
    await expect(count).toHaveText(unread(), { timeout: 3_000 });
  }).toPass({ timeout: 30_000 });
  expect(own()).toBe("1");
  await page.waitForTimeout(1500);
  await expect(dismissed).toHaveCount(0);
  await ctx.close();
});
