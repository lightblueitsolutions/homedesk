import { expect, test } from "@playwright/test";
import { untilLive } from "./live";
import { storageStateFor } from "./people";

// Staff documents (Phase 3 section 13, DL-1470 to DL-1489), signed in for real on local Supabase
// with storage. Every rule is tested in full in the database (99_staff_documents); here a field
// staff member sends their licence from the phone straight to the private bucket, cannot open it,
// and the Owner opens it through a 60-second link made only after the view is logged.

// A 1x1 JPEG.
const JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=",
  "base64",
);
const FIELD1 = "d1c00000-0000-4000-8000-000000000006";

test.describe.serial("staff documents", () => {
  test("a field staff member adds their own licence from the phone", async ({ browser }) => {
    const ctx = await browser.newContext({
      storageState: storageStateFor("field"),
      viewport: { width: 375, height: 800 },
    });
    const page = await ctx.newPage();
    await page.goto("/me/documents");
    await page.getByLabel("Document type").selectOption({ label: "Driving licence" });
    await page.getByLabel("Number", { exact: false }).fill("KL07 E2E 0001");
    await page.locator('input[type="file"]').setInputFiles({
      name: "licence.jpg",
      mimeType: "image/jpeg",
      buffer: JPEG,
    });
    await page.getByRole("button", { name: "Add document" }).click();
    await expect(page.getByRole("status")).toHaveText("Document added.");
    const row = page.locator(".sdoc-row").filter({ hasText: "Driving licence" }).first();
    await expect(row).toBeVisible();
    await expect(row.getByText("Upload not finished")).toHaveCount(0);
    // Their own list shows no number and no Open button: only the Owner and the permission open.
    await expect(row.getByText("KL07 E2E 0001")).toHaveCount(0);
    await expect(row.getByRole("button", { name: "Open", exact: true })).toHaveCount(0);
    await ctx.close();
  });

  test("the Owner opens it through a short-lived link and sees who opened it", async ({
    browser,
  }) => {
    const ctx = await browser.newContext({ storageState: storageStateFor("owner") });
    const page = await ctx.newPage();
    await page.goto(`/staff-documents?staff=${FIELD1}`);
    const row = page.locator(".sdoc-row").filter({ hasText: "KL07 E2E 0001" }).first();
    await expect(row).toBeVisible();
    const open = row.getByRole("button", { name: "Open", exact: true });
    await untilLive(open);
    const popup = page.waitForEvent("popup");
    await open.click();
    const opened = await popup;
    await opened.waitForURL(/token=/);
    expect(opened.url()).toContain("/storage/v1/object/sign/staff-documents/");
    await opened.close();
    await row.getByRole("button", { name: "Who opened it" }).click();
    await expect(row.locator(".sdoc-views li")).toHaveCount(1);
    await ctx.close();
  });

  test("a field staff member cannot reach the list", async ({ browser }) => {
    const ctx = await browser.newContext({ storageState: storageStateFor("field") });
    const page = await ctx.newPage();
    await page.goto("/staff-documents");
    await expect(page).not.toHaveURL(/staff-documents/);
    await ctx.close();
  });
});
