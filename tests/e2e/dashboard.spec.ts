import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// The dashboard, signed in for real (DL-350 to DL-359). Who sees which branch and figure is tested
// in full in the database (92_dashboard); here the screens show what the database sent.

test.describe("Dashboard as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("shows all locations by branch type, then one location with its services", async ({
    page,
  }) => {
    await page.goto("/dashboard");
    await expect(page.getByRole("heading", { name: "Dashboard", exact: true })).toBeVisible();
    await expect(
      page.locator(":is(#main, #app-topbar-actions)").getByRole("option", { name: "All branches" }),
    ).toBeAttached();
    // The demo company has a clinic and a collection centre: two types, never added up together.
    await expect(
      page.getByRole("heading", { name: "All Clinic branches", exact: true }),
    ).toBeVisible();
    await expect(
      page.getByRole("heading", { name: "All Collection centre branches", exact: true }),
    ).toBeVisible();
    await expect(page.getByText("Revenue", { exact: true }).first()).toBeVisible();

    // Inside the page: an alert for a waiting lead has an "Open" of its own.
    await page.getByRole("main").getByRole("button", { name: "Open", exact: true }).first().click();
    await expect(page).toHaveURL(/\/dashboard\?b=/);
    await expect(page.getByText("Services of the day")).toBeVisible();
    await expect(page.getByText("Revenue by workspace")).toBeVisible();

    await page.getByRole("button", { name: "Yesterday" }).click();
    await expect(page).toHaveURL(/d=\d{4}-\d{2}-\d{2}/);
    await expect(page.getByRole("button", { name: "Yesterday" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );

    // The browser's own back button brings back today, the button as well as the address.
    await page.goBack();
    await expect(page).not.toHaveURL(/[?&]d=/);
    await expect(page.getByRole("button", { name: "Today", exact: true })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
  });

  test("dashboard access lists the roles with toggles only", async ({ page }) => {
    await page.goto("/settings/dashboard");
    await expect(page.getByRole("heading", { name: "Dashboard access" })).toBeVisible();
    await expect(page.getByText("New view-only dashboard role")).toBeVisible();
    // The checkbox ban gate covers this route (tests/e2e/routes.ts).
    await expect(page.getByRole("switch").first()).toBeVisible();
  });
});

test.describe("Dashboard as a branch manager", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("sees one location at a time, without the all-locations view", async ({ page }) => {
    await page.goto("/dashboard");
    await expect(page.getByText("Services of the day")).toBeVisible();
    await expect(
      page.locator(":is(#main, #app-topbar-actions)").getByRole("option", { name: "All branches" }),
    ).toHaveCount(0);
  });

  test("cannot open dashboard access", async ({ page }) => {
    await page.goto("/settings/dashboard");
    await expect(page).not.toHaveURL(/\/settings\/dashboard/);
  });
});

test.describe("Dashboard as a field person", () => {
  test.use({ storageState: storageStateFor("field") });

  test("has no dashboard", async ({ page }) => {
    await page.goto("/dashboard");
    await expect(page.getByText(/You do not have dashboard access/)).toBeVisible();
    await expect(page.getByText("Revenue", { exact: true })).toHaveCount(0);
  });
});
