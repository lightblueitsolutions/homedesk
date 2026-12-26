import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, firstEntry, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// The next step on an order: one Dispatch button that asks for the person, and a refusal that
// names the empty detail and opens its box (DL-5401, DL-5402).
test.use({ actionTimeout: 15_000 });

const tag = (jobId: string) =>
  sql(
    `select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = '${jobId}'`,
  );

test("dispatch asks for the person and names what is missing", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const { id } = await firstEntry(page, W.pharmacy, {
    mobile: freshMobile(),
    name: "Dispatch Steps",
    needs: "One box",
  });
  const confirm = page.getByRole("button", { name: "Accept order" });
  await confirm.click();
  const detail = page.getByRole("switch", { name: "Prescription received" });
  const dispatch = page.getByRole("link", { name: "Dispatch", exact: true });
  const named = page.getByRole("alert").filter({ hasText: "Needed first: Prescription received." });

  await test.step("one Dispatch button; no plain move that is always refused", async () => {
    await expect(dispatch).toHaveCount(1);
    await expect(page.getByRole("button", { name: "Move to Dispatched" })).toHaveCount(0);
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "order page");
  });

  await test.step("the last step names the empty detail and opens its box", async () => {
    await page.getByRole("button", { name: /^(Move to Completed|Collect payment)/ }).click();
    await expect(named).toBeVisible();
    await expect(detail).toBeFocused();
  });

  await test.step("the dispatch panel names it too, and leads back to the box", async () => {
    await dispatch.click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(named).toBeVisible();
    expect(tag(id)).not.toBe("dispatched");
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "dispatch");
    await page.getByRole("link", { name: "Fill it now" }).click();
    await expect(detail).toBeFocused();
    await detail.click();
    await expect(detail).toHaveAttribute("aria-checked", "true");
  });

  await test.step("without the bill it does not leave; the office enters it (DL-5701)", async () => {
    await dispatch.click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(
      page.getByRole("alert").filter({ hasText: "The bill for this order is not entered yet" }),
    ).toBeVisible();
    expect(tag(id)).not.toBe("dispatched");
    await page.goto(`/jobs/${id}`);
    const add = page.getByRole("button", { name: "Add invoice row" });
    await untilLive(add);
    await add.click();
    const bill = page.getByRole("dialog");
    await bill.getByRole("textbox", { name: "Invoice number" }).fill("STEPS-1");
    await bill.getByRole("textbox", { name: "Amount" }).fill("120");
    await bill.getByRole("button", { name: "Save" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
  });

  await test.step("then it goes out with the person", async () => {
    await dispatch.click();
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Demo Field One" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();
    expect(tag(id)).toBe("dispatched");
  });
  await ctx.close();
});
