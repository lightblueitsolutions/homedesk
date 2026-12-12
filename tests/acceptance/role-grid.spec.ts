import { expect, test } from "@playwright/test";
import { contextAs } from "./helpers";

// Standard v4.1 step 12 (section 6.3, DL-2956..2960): the role grid, signed in for real as the Owner.
// New role in two steps, Auto-View, the half-on "Some" state, the reports master switch, the live
// summary, and no sideways scrolling on a phone.

test.describe("role grid (standard 6.3)", () => {
  test("the Owner makes a role in two steps with toggles only", async ({ browser, baseURL }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.owner");
    const page = await ctx.newPage();
    await page.goto("/staff/roles/new");
    const main = page.locator("#main");
    await expect(main.getByRole("list", { name: "Steps" })).toBeVisible();

    // Step 1: Details. Proceed without a name stays on step 1.
    await main.getByRole("button", { name: "Proceed" }).click();
    await expect(main.getByLabel("Role name")).toBeVisible();
    const name = `Grid test ${Date.now() % 100000}`;
    await main.getByLabel("Role name").fill(name);
    await main.getByLabel("Description").fill("Made by the role grid test");
    await main.getByRole("button", { name: "Proceed" }).click();

    // Step 2: Access. Edit on customer records turns View on (Auto-View) and the row reads "Some".
    await main
      .getByRole("switch", { name: "Customer records: Edit customers", exact: false })
      .click();
    await expect(
      main.getByRole("switch", { name: /^Customer records: View customers/ }),
    ).toHaveAttribute("aria-checked", "true");
    await expect(
      main.getByRole("switch", { name: "Full access: Customer records, Some" }),
    ).toHaveAttribute("data-state", "mixed");
    await expect(main.getByText(/^2 of \d+ permissions on$/)).toBeVisible();

    // The reports master switch turns every report on.
    await main.getByRole("switch", { name: "Full access to all reports" }).click();
    await expect(main.getByRole("switch", { name: "Full access: Points report" })).toHaveAttribute(
      "aria-checked",
      "true",
    );

    await main.getByRole("button", { name: "Proceed" }).click();
    await expect(page).toHaveURL(/\/staff\/roles\/[0-9a-f-]{36}$/);
    await expect(page.getByRole("heading", { level: 1, name })).toBeVisible();

    await page.goto("/staff/roles");
    await expect(page.locator("#main").getByText("Made by the role grid test")).toBeVisible();
    await ctx.close();
  });

  test("the grid does not scroll sideways on a phone", async ({ browser, baseURL }) => {
    const ctx = await contextAs(browser, baseURL!, "demo.owner");
    const page = await ctx.newPage();
    await page.setViewportSize({ width: 360, height: 800 });
    await page.goto("/staff/roles/d1e00000-0000-4000-8000-000000000001");
    await expect(page.getByRole("table", { name: "Work" })).toBeVisible();
    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(overflow).toBeLessThanOrEqual(0);
    await ctx.close();
  });
});
