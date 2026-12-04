import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// The Today board and the daily job sheet, signed in for real (Phase 1 section 12). Who sees which
// tile is tested in full in the database (88_today); here the screens show what the database sent.

test.describe("Today board as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("shows pending leads first, then every tile of section 12", async ({ page }) => {
    await page.goto("/");
    const pending = page.getByRole("heading", { name: /Pending leads/ });
    await expect(pending).toBeVisible();
    for (const title of [
      // The approved prototype's home panels (DL-2140).
      "Delayed now",
      "Orders today",
      "Workspaces",
      "Field staff now",
      "Announcements",
      "Jobs today by stage",
      "Out now",
      "Recorded sales today",
      "Cash in hand",
      "Pending verification",
    ]) {
      await expect(page.getByText(title, { exact: true }).first()).toBeVisible();
    }
    // The oldest waiting lead's timer ticks every second (its row on the home page, DL-2140).
    const timer = page.locator(".today-home__leads .jobs-timer__value").first();
    const first = await timer.textContent();
    await expect.poll(async () => timer.textContent(), { timeout: 4000 }).not.toBe(first);
  });

  test("the daily job sheet lists today's confirmed jobs, never a pending lead, and prints clean", async ({
    page,
  }) => {
    await page.goto("/today/sheet");
    await expect(page.getByRole("heading", { name: /Main|Clinic|·/ }).first()).toBeVisible();
    await expect(page.getByRole("link", { name: "PD-900002" })).toBeVisible();
    await expect(page.getByRole("link", { name: "PD-900001" })).toHaveCount(0);
    await expect(page.getByRole("button", { name: /Download PDF/ })).toBeVisible();
    await page.emulateMedia({ media: "print" });
    await expect(page.locator(".app-topbar")).toBeHidden();
    await expect(page.getByRole("button", { name: /Download PDF/ })).toBeHidden();
    await expect(page.getByRole("link", { name: "PD-900002" })).toBeVisible();
  });
});

test.describe("Today board as a field person", () => {
  test.use({ storageState: storageStateFor("field") });

  test("shows no tile and no figure", async ({ page }) => {
    await page.goto("/");
    await expect(page.getByText(/Nothing to show here for your role/)).toBeVisible();
    await expect(page.getByText("Recorded sales today")).toHaveCount(0);
    await expect(page.getByText("Cash in hand", { exact: true })).toHaveCount(0);
  });

  test("cannot open the daily job sheet", async ({ page }) => {
    await page.goto("/today/sheet");
    await expect(page).not.toHaveURL(/\/today\/sheet/);
    await expect(page.getByRole("button", { name: /Download PDF/ })).toHaveCount(0);
  });
});
