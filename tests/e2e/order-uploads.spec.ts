import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Order uploads (P1-M8, DL-400), signed in for real on local Supabase with storage. The demo seed
// asks for an optional photo or PDF on Pharmacy delivery orders. Every rule (mandatory, stage,
// type, limit, who) is tested in full in the database (92_order_uploads); here the screens show
// the rule and a photo really reaches private storage and opens through a short-lived link.

// A 1x1 JPEG.
const JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=",
  "base64",
);

test.describe("order uploads on the job sheet", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("shows the workspace's instruction and adds a photo to private storage", async ({
    page,
  }) => {
    await page.goto("/jobs/d1e00000-0000-4000-8000-000000000002");
    const panel = page.getByTestId("order-uploads");
    await expect(panel.getByRole("heading", { name: "Order photo or file" })).toBeVisible();
    await expect(
      panel.getByText("Photo of the prescription, if the customer has one"),
    ).toBeVisible();
    await expect(panel.getByText("Optional")).toBeVisible();
    const before = await panel.locator(".order-uploads__files li").count();
    await panel.locator('input[type="file"]').setInputFiles({
      name: "prescription.jpg",
      mimeType: "image/jpeg",
      buffer: JPEG,
    });
    await expect(panel.locator(".order-uploads__files li")).toHaveCount(before + 1);
    const row = panel.locator(".order-uploads__files li").last();
    await expect(row.getByText("prescription.jpg")).toBeVisible();
    // Viewing opens a signed link that expires, never a public address.
    const popup = page.waitForEvent("popup");
    await row.getByRole("button", { name: "View" }).click();
    const opened = await popup;
    expect(opened.url()).toContain("token=");
    await opened.close();
  });
});

test.describe("order uploads settings", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("each workspace has separate toggles for orders and recurring orders", async ({ page }) => {
    await page.goto("/settings/uploads");
    const orders = page.getByTestId("upload-rule-one_off");
    const recurring = page.getByTestId("upload-rule-recurring");
    await expect(orders.getByRole("switch", { name: "Ask for a photo or file" })).toHaveAttribute(
      "aria-checked",
      "true",
    );
    await expect(
      recurring.getByRole("switch", { name: "Ask for a photo or file" }),
    ).toHaveAttribute("aria-checked", "false");
    await expect(orders.getByRole("switch", { name: "Needed" })).toHaveAttribute(
      "aria-checked",
      "false",
    );
  });
});
