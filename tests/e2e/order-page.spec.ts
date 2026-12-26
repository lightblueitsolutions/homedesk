import { expect, test, type Page } from "@playwright/test";
import { storageStateFor } from "./people";

// The order page tells the whole story of one order (M4B, TC-P22M4-01), signed in for real on local
// Supabase with storage. Every rule is tested in full in the database (99_m4b_order_page); here the
// screens really add a note, take a wrong photo away, and tell both in the order's history.

const ORDER = "/jobs/d1e00000-0000-4000-8000-000000000002";
// A 1x1 JPEG.
const JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=",
  "base64",
);
const panelOf = (page: Page, title: string) =>
  page.locator("section.jobs-panel", {
    has: page.getByRole("heading", { name: title, exact: true }),
  });

test.describe("the order page", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("keeps a staff note, takes it away with a reason, and tells both in the history", async ({
    page,
  }) => {
    const note = `Side gate ${Date.now()}`;
    await page.goto(ORDER);
    const notes = page.getByTestId("job-notes");
    await notes.getByLabel("New note").fill(note);
    await notes.getByRole("button", { name: "Add note" }).click();
    const row = notes.locator("li", { hasText: note });
    await expect(row).toHaveCount(1);
    await expect(notes.getByLabel("New note")).toHaveValue("");
    await row.getByRole("button", { name: "Remove" }).click();
    const box = page.getByRole("dialog");
    await box.getByRole("textbox").fill(`Not this order ${note}`);
    await box.getByRole("button", { name: "Remove" }).click();
    await expect(row).toHaveCount(0);
    const history = panelOf(page, "History");
    await expect(
      history.getByText(`Staff note removed · Not this order ${note}`, { exact: true }),
    ).toBeVisible();
    await expect(history.getByText("Staff note added").first()).toBeVisible();
  });

  test("a wrong photo is taken off the order", async ({ page }) => {
    const name = `wrong-${Date.now()}.jpg`;
    await page.goto(ORDER);
    const photos = panelOf(page, "Photos");
    await photos
      .locator('input[type="file"]')
      .setInputFiles({ name, mimeType: "image/jpeg", buffer: JPEG });
    await photos.getByRole("button", { name: "Upload" }).click();
    const row = photos.locator(".jobs-files li", { hasText: name });
    await expect(row).toHaveCount(1);
    await row.getByRole("button", { name: "Remove" }).click();
    const box = page.getByRole("dialog");
    await box.getByRole("textbox").fill(name);
    await box.getByRole("button", { name: "Remove" }).click();
    await expect(row).toHaveCount(0);
    await expect(panelOf(page, "History").getByText(`Job photo removed · ${name}`)).toBeVisible();
  });

  for (const width of [360, 768, 1280])
    test(`nothing runs off the side at ${width} px`, async ({ page }) => {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(ORDER);
      await expect(page.getByTestId("job-notes")).toBeVisible();
      const over = await page.evaluate(
        () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
      );
      expect(over).toBe(0);
    });
});
