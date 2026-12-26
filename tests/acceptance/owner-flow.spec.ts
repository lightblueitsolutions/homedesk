import { expect, test } from "@playwright/test";
import {
  W,
  contextAs,
  expectNoSidewaysScroll,
  firstEntry,
  freshMobile,
  phone,
  sql,
  timerSeconds,
} from "./helpers";
import { untilLive } from "../e2e/live";

// Phase 1 acceptance (T12): Ibrahim's whole flow, end to end, in Demo Healthcare.
// First entry -> pending lead -> department confirms -> first stage -> tenant stages -> dispatch ->
// field phone -> bill and payment -> complete -> gone from the board.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

test("the owner's flow, from first entry to delivered, by reception, desk and field", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const desk = await contextAs(browser, baseURL!, "demo.reception", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await desk.newPage();
  const mobile = freshMobile();
  let jobId = "";
  let jobNumber = "";

  await test.step("R1/R2: reception records the request on one screen (workspace and address included) in under 10 seconds", async () => {
    const r = await firstEntry(page, W.pharmacy, {
      mobile,
      name: "Acceptance Flow Patient",
      needs: "Paracetamol, 10 strips",
    });
    jobId = r.id;
    expect(r.ms, "first entry save time").toBeLessThan(10_000);
    jobNumber = (await page.getByRole("heading", { level: 1 }).textContent())!.trim();
    // Pharmacy delivery has Pending leads switched on, so the entry waits as a pending lead. The
    // page's own status line always holds it; on screen it shows there or in the top bar's copy
    // (DL-2011, DL-2012).
    await expect(page.locator("#main").getByText("Pending lead", { exact: true })).toBeAttached();
    await expect(
      page
        .locator("#main, #app-topbar-title")
        .getByText("Pending lead", { exact: true })
        .filter({ visible: true })
        .first(),
    ).toBeVisible();
    expect(sql(`select is_pending_lead from public.jobs where id = '${jobId}'`)).toBe("t");
  });

  await test.step("R3: pending leads are first and largest on the workspace home, oldest on top, with a live seconds timer", async () => {
    await page.goto(`/jobs?w=${W.pharmacy}`);
    const pending = page.locator(".jobs-pending");
    await expect(pending.getByRole("link", { name: jobNumber })).toBeVisible();
    // First on the screen: above every stage column.
    const pendingTop = (await pending.boundingBox())!.y;
    const stageTop = (await page.locator(".jobs-stages").boundingBox())!.y;
    expect(pendingTop).toBeLessThan(stageTop);
    // Oldest on top: the order on screen is the order they were entered. Other acceptance files run
    // beside this one and enter leads here too, so the screen and the database are read together
    // until they show the same moment.
    await expect(async () => {
      await page.reload();
      await expect(pending.getByRole("link", { name: jobNumber })).toBeVisible();
      const shown = await pending.locator(".jobs-lead .jobs-number").allTextContents();
      const byAge = sql(
        `select string_agg(job_number, ',' order by created_at) from public.jobs
         where workspace_id = '${W.pharmacy}' and is_pending_lead and cancelled_at is null`,
      ).split(",");
      expect(shown.map((s) => s.trim())).toEqual(byAge);
    }).toPass({ timeout: 30_000 });
    // Large: the waiting timer is bigger than ordinary text, and it ticks every second.
    const timer = pending
      .locator(".jobs-lead", { hasText: jobNumber })
      .locator(".jobs-timer--big .jobs-timer__value");
    const size = await timer.evaluate((el) => parseFloat(getComputedStyle(el).fontSize));
    expect(size, "pending lead timer font size in px").toBeGreaterThanOrEqual(24);
    const before = timerSeconds(await timer.textContent());
    await expect
      .poll(async () => timerSeconds(await timer.textContent()), { timeout: 5000 })
      .toBeGreaterThan(before);
  });

  await test.step("R5: the queue staff are notified that a pending lead is waiting (bell)", async () => {
    const notified = sql(
      `select count(*) from public.notifications n
       join public.staff_profiles s on s.id = n.recipient_staff_id
       where n.event_key = 'jobs.pending_lead_waiting' and n.record_id = '${jobId}'
         and s.username = 'demo.manager'`,
    );
    expect(Number(notified)).toBe(1);
    const manager = await contextAs(browser, baseURL!, "demo.manager", {
      viewport: { width: 1366, height: 900 },
    });
    const m = await manager.newPage();
    await m.goto("/");
    // A tap before the page has finished starting up is lost (seen in CI once the top bar gained
    // the Help button, DL-2345): tap again until the bell says its panel is open. The check below
    // is unchanged.
    const bell = m.getByRole("button", { name: /^Notifications/ });
    await expect(async () => {
      if ((await bell.getAttribute("aria-expanded")) !== "true") await bell.click();
      await expect(bell).toHaveAttribute("aria-expanded", "true", { timeout: 1000 });
    }).toPass({ timeout: 10_000 });
    await expect(
      m.locator(".msg-bell__panel").getByText(new RegExp(`Pending lead waiting: ${jobNumber}`)),
    ).toBeVisible();
    await manager.close();
  });

  await test.step("R2: the department confirms; the order moves to the first stage", async () => {
    await page.goto(`/jobs?w=${W.pharmacy}`);
    const accept = page
      .locator(".jobs-lead", { hasText: jobNumber })
      .getByRole("button", { name: "Accept order" });
    await untilLive(accept);
    await accept.click();
    await expect(
      page.getByRole("status").filter({ hasText: `${jobNumber} accepted` }),
    ).toBeVisible();
    await expect(page.locator(".jobs-pending").getByRole("link", { name: jobNumber })).toHaveCount(
      0,
    );
    await expect(
      page.getByRole("region", { name: /^New \d+/ }).getByRole("link", { name: jobNumber }),
    ).toBeVisible();
  });

  await test.step("R4: every order shows two live timers: since entry and since the last stage change", async () => {
    const card = page.locator(".jobs-card", { hasText: jobNumber });
    const entry = card
      .locator(".jobs-timer", { hasText: "Since entry" })
      .locator(".jobs-timer__value");
    const stage = card
      .locator(".jobs-timer", { hasText: "In this stage" })
      .locator(".jobs-timer__value");
    await expect(entry).toBeVisible();
    await expect(stage).toBeVisible();
    const e0 = timerSeconds(await entry.textContent());
    const s0 = timerSeconds(await stage.textContent());
    expect(e0).toBeGreaterThanOrEqual(s0);
    await expect
      .poll(async () => timerSeconds(await stage.textContent()), { timeout: 5000 })
      .toBeGreaterThan(s0);
    await expect
      .poll(async () => timerSeconds(await entry.textContent()), { timeout: 5000 })
      .toBeGreaterThan(e0);
  });

  await test.step("R2: the order moves through the company's own stages", async () => {
    await page.goto(`/jobs/${jobId}`);
    await untilLive(page.getByRole("switch", { name: "Prescription received" }));
    await page.getByRole("switch", { name: "Prescription received" }).click();
    await expect(page.getByRole("switch", { name: "Prescription received" })).toHaveAttribute(
      "aria-checked",
      "true",
    );
    await page.getByRole("button", { name: "Move to Ready" }).click();
    await expect(page.getByRole("button", { name: "Back to New" })).toBeVisible();
    // The stage change restarts the "in this stage" timer, not the "since entry" one.
    const hist = sql(`select count(*) from public.job_stage_history where job_id = '${jobId}'`);
    expect(Number(hist)).toBeGreaterThanOrEqual(3);
  });

  await test.step("the desk types the bill from its billing software, before the order leaves (DL-5701)", async () => {
    await page.goto(`/jobs/${jobId}`);
    await untilLive(page.getByRole("button", { name: "Add invoice row" }));
    await page.getByRole("button", { name: "Add invoice row" }).click();
    const d = page.getByRole("dialog");
    await d.getByRole("textbox", { name: "Invoice number" }).fill(`ACC-${mobile}`);
    await d.getByRole("textbox", { name: "Amount" }).fill("250");
    await d.getByRole("button", { name: "Save" }).click();
    await expect(page.locator("section.money-panel")).toContainText(/Balance due\s*₹250\.00/);
  });

  await test.step("dispatch to a field person", async () => {
    await page.goto(`/jobs/${jobId}/dispatch`);
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();
    expect(
      sql(
        `select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${jobId}'`,
      ),
    ).toBe("dispatched");
  });

  const field = await contextAs(browser, baseURL!, "demo.field1", phone);
  const fp = await field.newPage();

  await test.step("R8: the field person sees current and upcoming services and the route on the phone", async () => {
    await fp.goto("/field");
    await expect(fp.getByRole("tab", { name: /Upcoming/ })).toHaveAttribute(
      "aria-selected",
      "true",
    );
    const item = fp.getByRole("link", { name: `Open job ${jobNumber}` });
    await expect(item).toBeVisible();
    await expect(item).toContainText("Since entry");
    await expect(item).toContainText("In this stage");
    // Each timer's label stands above its value, never run into it (DL-5406).
    const label = await item.getByText("Since entry").boundingBox();
    const value = await item.locator(".jobs-timer__value").first().boundingBox();
    expect(value!.y).toBeGreaterThanOrEqual(label!.y + label!.height);
    await expect(fp.getByRole("link", { name: "Open route in maps" })).toHaveAttribute(
      "href",
      /google\.com\/maps\/dir/,
    );
    await expect(fp.getByRole("timer")).toHaveCount(0); // no clock on the phone
    for (const w of [320, 360, 390]) await expectNoSidewaysScroll(fp, w, "/field");
  });

  await test.step("R8: the field job screen: call, open in maps, one big action", async () => {
    await fp.setViewportSize({ width: 390, height: 844 });
    await fp.goto(`/field/jobs/${jobId}`);
    await expect(fp.getByRole("link", { name: "Call" })).toHaveAttribute("href", /^tel:/);
    await expect(fp.getByRole("link", { name: "Open in maps" })).toBeVisible();
    const main = fp.getByRole("button", { name: "Deliver this order" });
    const box = (await main.boundingBox())!;
    expect(box.height, "main action is a big tap target").toBeGreaterThanOrEqual(44);
    await main.click();
    await expect(fp.getByText("Out for delivery", { exact: true })).toBeVisible();
    for (const w of [320, 360, 390]) await expectNoSidewaysScroll(fp, w, "field job");
  });

  await test.step("Pay on delivery: nothing is asked before the last step (DL-854)", async () => {
    await fp.setViewportSize({ width: 390, height: 844 });
    await fp.goto(`/field/jobs/${jobId}`);
    // The balance is not listed as a blocker: it is collected in the last step itself.
    await expect(fp.getByRole("region", { name: "Before completing" })).toHaveCount(0);
    await expect(fp.getByRole("button", { name: "Take final payment" })).toHaveCount(0);
  });

  await test.step("R7: at delivery the field person collects the balance and completes in one save", async () => {
    await fp.getByRole("button", { name: "Collect payment and complete" }).click();
    const d = fp.getByRole("dialog");
    // The office's bill is shown to the field person, never asked again (DL-5701).
    await expect(d.getByRole("list", { name: "Bill" })).toContainText(`ACC-${mobile}`);
    await expect(d.getByRole("textbox", { name: "Invoice number" })).toHaveCount(0);
    await expect(d).toContainText("₹250.00");
    await d.getByRole("radio", { name: "Cash" }).click();
    await expect(d).toContainText("Full amount covered.");
    for (const w of [320, 360]) await expectNoSidewaysScroll(fp, w, "collect payment on the phone");
    await fp.setViewportSize({ width: 390, height: 844 });
    await d.getByRole("button", { name: /Collect ₹250\.00 and complete/ }).click();
    await expect(fp.getByText("This job is completed.")).toBeVisible();
    expect(
      sql(
        `select count(*) from public.payments where job_id = '${jobId}' and kind = 'final' and amount = 250`,
      ),
    ).toBe("1");
    await fp.goto("/field");
    await fp.getByRole("tab", { name: /Completed/ }).click();
    await expect(fp.getByText(jobNumber)).toBeVisible();
  });

  await test.step("R3: a delivered order shows in the board's Delivered column, and is hidden when the Owner switches that column off", async () => {
    await page.goto(`/jobs?w=${W.pharmacy}`);
    await expect(page.getByRole("heading", { name: "Pharmacy delivery", level: 1 })).toBeVisible();
    // The Delivered column is on by default: today's delivered order sits in it. Its timer has
    // stopped at the time the order took (DL-5403).
    const delivered = page.locator('.jobs-stage[data-kind="delivered"]');
    await expect(delivered.getByRole("link", { name: jobNumber })).toHaveCount(1);
    const card = delivered.locator(".jobs-card", { hasText: jobNumber });
    await expect(card).toContainText("Total time");
    const took = Number(
      sql(
        `select floor(extract(epoch from completed_at - created_at)) from public.jobs where id = '${jobId}'`,
      ),
    );
    const total = card.locator(".jobs-timer__value");
    await expect(total).toHaveCount(1);
    expect(timerSeconds(await total.textContent())).toBe(took);
    await page.waitForTimeout(2500);
    expect(timerSeconds(await total.textContent())).toBe(took);
    // It never sits in an open stage column.
    await expect(
      page
        .locator('.jobs-stage:not([data-kind="delivered"])')
        .getByRole("link", { name: jobNumber }),
    ).toHaveCount(0);
    // Switched off (the Owner's switch), the column is hidden but the order is kept.
    sql(`update public.workspaces set is_delivered_column_on = false where id = '${W.pharmacy}'`);
    try {
      await page.goto(`/jobs?w=${W.pharmacy}`);
      await expect(
        page.getByRole("heading", { name: "Pharmacy delivery", level: 1 }),
      ).toBeVisible();
      await expect(page.getByRole("link", { name: jobNumber })).toHaveCount(0);
    } finally {
      sql(`update public.workspaces set is_delivered_column_on = true where id = '${W.pharmacy}'`);
    }
    expect(
      sql(
        `select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${jobId}'`,
      ),
    ).toBe("completed");
  });

  await field.close();
  await desk.close();
});
