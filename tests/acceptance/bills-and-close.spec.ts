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

// Bills as three people see them (DL-5701, DL-5704, DL-5706): the
// office enters the bill, the customer pays less at the door, the rest stands on "Balance due"
// until it is paid. Every rule is tested in full in the database (99_m3_bills); here the screens
// lead people through them.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

test("a bill paid short and its balance", async ({ browser, baseURL }) => {
  test.setTimeout(180_000);
  const desk = await contextAs(browser, baseURL!, "demo.manager", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await desk.newPage();
  const field = await contextAs(browser, baseURL!, "demo.field1", phone);
  const fp = await field.newPage();
  const { id } = await firstEntry(page, W.pharmacy, {
    mobile: freshMobile(),
    name: "Paid Less Customer",
    needs: "Two boxes",
  });
  const number = sql(`select job_number from public.jobs where id = '${id}'`);

  await test.step("the office enters the bill and sends the order out", async () => {
    await page.getByRole("button", { name: "Accept order" }).click();
    const detail = page.getByRole("switch", { name: "Prescription received" });
    await untilLive(detail);
    await detail.click();
    await expect(detail).toHaveAttribute("aria-checked", "true");
    await page.getByRole("button", { name: "Add invoice row" }).click();
    const bill = page.getByRole("dialog");
    await bill.getByRole("textbox", { name: "Invoice number" }).fill("SHORT-1");
    await bill.getByRole("textbox", { name: "Amount" }).fill("500");
    await bill.getByRole("button", { name: "Save" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
    await page.goto(`/jobs/${id}/dispatch`);
    const who = page.getByRole("combobox", { name: "Assigned staff" });
    await untilLive(who);
    await who.selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();
  });

  await test.step("at the door the customer pays less: a reason, and the bill stays as it is", async () => {
    await fp.goto(`/field/jobs/${id}`);
    const start = fp.getByRole("button", { name: "Deliver this order" });
    await untilLive(start);
    await start.click();
    const collect = fp.getByRole("button", { name: "Collect payment and complete" });
    await expect(collect).toBeVisible();
    await expect(fp.getByRole("button", { name: "Add invoice row" })).toHaveCount(0);
    await collect.click();
    const d = fp.getByRole("dialog");
    await expect(d.getByRole("list", { name: "Bill" })).toContainText("SHORT-1");
    await d.getByRole("radio", { name: "Cash" }).click();
    await d.getByRole("textbox", { name: "Amount" }).fill("300");
    const done = d.getByRole("button", { name: /and complete$/ });
    await expect(done).toBeDisabled();
    await d.getByRole("switch", { name: "The customer paid less" }).click();
    await expect(done).toBeDisabled(); // not without the reason
    await d.getByRole("textbox", { name: "Reason" }).fill("Will pay the rest on Friday");
    for (const w of [320, 360, 390]) await expectNoSidewaysScroll(fp, w, "paid less");
    await d.getByRole("button", { name: "Collect ₹300.00 and complete" }).click();
    await expect(fp.getByText("This job is completed.")).toBeVisible();
    expect(sql(`select sum(amount) from public.invoice_rows where job_id = '${id}'`)).toBe(
      "500.00",
    );
  });

  await test.step("the rest stands on Balance due with the reason", async () => {
    await page.goto("/money/due");
    const row = page.getByRole("listitem").filter({ hasText: number });
    await expect(row).toContainText("₹200.00");
    await expect(row).toContainText("Will pay the rest on Friday");
    for (const w of [360, 768, 1280]) await expectNoSidewaysScroll(page, w, "/money/due");
  });

  await test.step("the late payment is recorded by the office and leaves the list", async () => {
    await page.goto(`/jobs/${id}`);
    const late = page.getByRole("button", { name: "Record a later payment" });
    await untilLive(late);
    await late.click();
    const d = page.getByRole("dialog");
    await d.getByRole("combobox", { name: "Payment mode" }).selectOption({ label: "Cash" });
    await d.getByRole("textbox", { name: "Amount" }).fill("200");
    await d.getByRole("button", { name: "Save payment" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
    await page.goto("/money/due");
    await expect(page.getByRole("listitem").filter({ hasText: number })).toHaveCount(0);
  });
  await field.close();
  await desk.close();
});

test("money taken before a cancellation is given back by the office", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const desk = await contextAs(browser, baseURL!, "demo.manager", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await desk.newPage();
  const { id } = await firstEntry(page, W.pharmacy, {
    mobile: freshMobile(),
    name: "Refund Customer",
    needs: "One box",
  });
  const number = sql(`select job_number from public.jobs where id = '${id}'`);
  const pay = async (button: string, amount: string, reason?: string) => {
    const open = page.getByRole("button", { name: button, exact: true });
    await untilLive(open);
    await open.click();
    const d = page.getByRole("dialog");
    await d.getByRole("combobox", { name: "Payment mode" }).selectOption({ label: "Cash" });
    await d.getByRole("textbox", { name: "Amount" }).fill(amount);
    if (reason) await d.getByRole("textbox", { name: "Reason" }).fill(reason);
    await d.getByRole("button", { name: "Save payment" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
  };
  await page.getByRole("button", { name: "Accept order" }).click();
  await expect(page.getByRole("button", { name: "Accept order" })).toHaveCount(0);
  await pay("Take advance", "150");

  await page.getByRole("button", { name: "Cancel job" }).click();
  const cancel = page.getByRole("dialog");
  await cancel.getByRole("combobox", { name: "Reason" }).selectOption({ index: 1 });
  await cancel.getByRole("textbox", { name: "Explanation" }).fill("Ordered twice");
  await cancel.getByRole("button", { name: "Cancel order" }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);

  await page.goto("/money/due");
  const back = page
    .getByRole("region", { name: "Money to give back" })
    .getByRole("listitem")
    .filter({ hasText: number });
  await expect(back).toContainText("₹150.00");
  await back.getByRole("link", { name: number }).click();
  await pay("Refund", "150", "Order cancelled");
  await page.goto("/money/due");
  await expect(page.getByRole("listitem").filter({ hasText: number })).toHaveCount(0);
  await desk.close();
});
