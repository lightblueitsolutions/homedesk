import { expect, test } from "@playwright/test";
import { staffIds } from "../e2e/people";
import { contextAs, sql } from "./helpers";

// Phase 1 acceptance finding A1 (company admin screens of sections 3.2, 4.1 and 13), built in
// P1-M6. These were "expected to fail" marks in known-gaps.spec.ts until the screens existed;
// they are now ordinary checks that the Owner can open each screen.

test.describe("A1: company admin screens of Phase 1 sections 3.2, 4.1 and 13", () => {
  for (const [path, heading] of [
    ["/staff", /Staff/],
    ["/staff/roles", /Roles/],
    ["/branches", /Branches/],
    ["/settings/company", /Company settings/],
    ["/activity", /Audit Trail/],
  ] as const) {
    test(`the Owner can open ${path}`, async ({ browser, baseURL }) => {
      const ctx = await contextAs(browser, baseURL!, "demo.owner");
      const page = await ctx.newPage();
      const res = await page.goto(path);
      expect(res?.status()).toBe(200);
      await expect(page.getByRole("heading", { level: 1, name: heading })).toBeVisible({
        timeout: 3000,
      });
      await ctx.close();
    });
  }
});

// Standard 8.1 §5.6 (DL-5941): an Owner's email is locked, everybody else's is not.
test("an Owner's page says how to move to a new email", async ({ browser, baseURL }) => {
  // The demo Owner has no email: they give the first one, and from then on it is locked.
  const noEmail = () =>
    sql(`update public.staff_profiles set email = null where id = '${staffIds["demo.owner"]}'`);
  noEmail();
  const ctx = await contextAs(browser, baseURL!, "demo.owner");
  const page = await ctx.newPage();
  const at = (username: keyof typeof staffIds) => page.goto(`/staff/${staffIds[username]}`);
  const email = page.getByRole("textbox", { name: /^Email/ });
  await at("demo.field1");
  await expect(email).toBeEnabled();
  await at("demo.owner");
  await expect(email).toHaveValue("");
  await email.fill("demo.owner@test.invalid");
  await page.getByRole("button", { name: "Save", exact: true }).first().click();
  await expect(email).toBeDisabled();
  await expect(page.getByText(/An Owner's email is the key to the company/)).toBeVisible();
  for (const width of [360, 768, 1280]) {
    await page.setViewportSize({ width, height: 900 });
    expect(
      await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth),
    ).toBeLessThanOrEqual(0);
  }
  await ctx.close();
  noEmail();
});
