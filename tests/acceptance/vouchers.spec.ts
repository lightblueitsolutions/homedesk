import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, firstEntry, freshMobile, sql } from "./helpers";

// Vouchers and points, from the settings screen to an order (Phase 3 sections 4.1 and 5.2). The
// database rules are tested in 97_vouchers and 97_points; this proves the screens reach them.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const DEMO = "d1000000-0000-4000-8000-000000000000";
const NAME = `Acceptance 10 percent ${Date.now()}`;

// Whatever happens in between, the demo company is left as it was.
test.afterAll(() => {
  sql(`update public.vouchers set is_active = false where name = '${NAME}'`);
  sql(
    `update public.loyalty_settings set no_earn_workspace_ids = array_remove(no_earn_workspace_ids, '${W.lab}'::uuid)
     where tenant_id = '${DEMO}'`,
  );
});

test("the Owner makes a voucher and it comes off an order", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const ok = page.locator(".app-main[data-running]");

  await test.step("the form lists the company's workspaces, and the voucher saves", async () => {
    await page.goto("/settings/vouchers");
    await expect(ok).toHaveCount(1);
    await page.getByRole("button", { name: "New voucher" }).click();
    const form = page.getByRole("form", { name: "New voucher" });
    for (const name of ["Pharmacy delivery", "Lab sample collection", "Injection visit"])
      await expect(form.getByRole("switch", { name })).toBeVisible();
    // Only on one workspace, so the next step can prove the limit is kept.
    await form.getByRole("switch", { name: "Lab sample collection" }).click();
    await form.getByRole("switch", { name: "Injection visit" }).click();
    await form.getByRole("textbox", { name: "Name" }).fill(NAME);
    await form.getByRole("button", { name: "% off" }).click();
    await form.getByRole("textbox", { name: "Percentage off" }).fill("10");
    await form.getByRole("textbox", { name: /^Most it can take off/ }).fill("50");
    await form.getByRole("textbox", { name: /^Total uses/ }).fill("1");
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "voucher form");
    await form.getByRole("button", { name: "Save voucher" }).click();
    await expect(page.getByRole("heading", { name: NAME })).toBeVisible();
  });

  await test.step("staff pick it on an order: 10 percent, never above the maximum", async () => {
    const order = await firstEntry(page, W.pharmacy, {
      mobile: freshMobile(),
      name: "Voucher Customer",
      needs: "Voucher test",
    });
    const card = page.getByRole("region", { name: "Voucher" });
    await card.getByRole("combobox").selectOption({ label: NAME });
    await card.getByRole("textbox", { name: /Bill before discount/ }).fill("1000");
    await card.getByRole("button", { name: "Apply voucher" }).click();
    // The sentence that only a saved voucher shows. "₹50.00" alone is already on the card before the
    // save: the picked voucher's own description says "at most ₹50.00".
    await expect(card.getByText(/^Give ₹50\.00 off/)).toBeVisible();
    expect(
      sql(
        `select u.discount_amount from public.voucher_uses u join public.vouchers v on v.id = u.voucher_id
         where v.name = '${NAME}' and u.job_id = '${order.id}'`,
      ),
    ).toBe("50.00");
  });

  await test.step("its one use is gone, so the next order is not offered it", async () => {
    await firstEntry(page, W.pharmacy, {
      mobile: freshMobile(),
      name: "Voucher Customer Two",
      needs: "Voucher test two",
    });
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(page.getByRole("option", { name: NAME })).toHaveCount(0);
  });

  await test.step("an order of a workspace that is off for the voucher is not offered it", async () => {
    sql(`update public.vouchers set uses_limit = null where name = '${NAME}'`);
    await firstEntry(page, W.lab, {
      mobile: freshMobile(),
      name: "Voucher Customer Three",
      needs: "Voucher test three",
    });
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(page.getByRole("option", { name: NAME })).toHaveCount(0);
  });
  await ctx.close();
});

test("the Owner chooses which workspaces give points", async ({ browser, baseURL }) => {
  const off = `select no_earn_workspace_ids::text from public.loyalty_settings where tenant_id = '${DEMO}'`;
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  await page.goto("/settings/loyalty");
  await expect(page.locator(".app-main[data-running]")).toHaveCount(1);
  const form = page.getByRole("form", { name: "Loyalty points" });
  for (const name of ["Pharmacy delivery", "Lab sample collection", "Injection visit"])
    await expect(form.getByRole("switch", { name })).toBeVisible();
  for (const width of [360, 768, 1280])
    await expectNoSidewaysScroll(page, width, "loyalty settings");
  const lab = form.getByRole("switch", { name: "Lab sample collection" });
  await lab.click();
  await form.getByRole("button", { name: "Save" }).click();
  await expect.poll(() => sql(off)).toContain(W.lab);
  // Put it back, so the demo company's settings stay as they were.
  await lab.click();
  await form.getByRole("button", { name: /^Save/ }).click();
  await expect.poll(() => sql(off)).not.toContain(W.lab);
  await ctx.close();
});
