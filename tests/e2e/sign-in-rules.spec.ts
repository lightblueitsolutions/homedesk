import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 §5.3/§5.5/§8 (DL-3140..3142): the Sign-in Rules screen sits in the Settings menu
// for the Super Admin only, and shows the sign-out rules, the mobile sign-in switch and the
// company's signed-in devices (the visitor's own marked "This device"). Nothing is saved here,
// so other tests keep the demo company's rules.
test.describe("as owner", () => {
  test.use({ storageState: storageStateFor("owner") });
  test("Sign-in Rules shows rules, mobile switch and devices", async ({ page }) => {
    await page.goto("/settings/sign-in");
    await page.waitForLoadState("networkidle");
    await expect(page.getByRole("navigation", { name: "Settings menu" })).toBeVisible();
    await expect(page.getByRole("heading", { name: "Automatic sign-out" })).toBeVisible();
    await expect(page.getByLabel("Automatic sign-out after inactivity")).toBeVisible();
    await expect(
      page.getByRole("switch", { name: /People may sign in with their mobile number/ }),
    ).toBeVisible();
    await expect(page.getByRole("heading", { name: "Signed-in devices" })).toBeVisible();
    await expect(page.getByText("This device")).toBeVisible();
  });
});

test.describe("as staff", () => {
  test.use({ storageState: storageStateFor("staff") });
  test("Sign-in Rules is not open to other staff", async ({ page }) => {
    await page.goto("/settings/sign-in");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).not.toBe("/settings/sign-in");
  });
});
