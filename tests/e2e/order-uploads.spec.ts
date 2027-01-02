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

/**
 * A valid JPEG of about `mb` megabytes, like a phone camera photo (review of PR 36, B1: files sent
 * through the server were capped at 1 MB). Padding goes in JPEG comment segments.
 */
function photoOf(mb: number): Buffer {
  const parts: Buffer[] = [JPEG.subarray(0, 2)];
  let left = Math.round(mb * 1024 * 1024);
  while (left > 0) {
    const n = Math.min(65533, left);
    const seg = Buffer.alloc(n + 4);
    seg[0] = 0xff;
    seg[1] = 0xfe;
    seg.writeUInt16BE(n + 2, 2);
    for (let i = 4; i < seg.length; i++) seg[i] = (i * 31) & 0xff;
    parts.push(seg);
    left -= n;
  }
  parts.push(JPEG.subarray(2));
  return Buffer.concat(parts);
}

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
      buffer: photoOf(3.5),
    });
    await expect(panel.locator(".order-uploads__files li")).toHaveCount(before + 1);
    const row = panel.locator(".order-uploads__files li").last();
    await expect(row.getByText("prescription.jpg")).toBeVisible();
    // Viewing opens a signed link that expires, never a public address.
    const popup = page.waitForEvent("popup");
    await row.getByRole("button", { name: "View" }).click();
    const opened = await popup;
    // The tab opens with the press, the link follows (DL-6236).
    await expect.poll(() => opened.url()).toContain("token=");
    await opened.close();
  });

  test("a photo over the company's largest file is stopped before sending, with both sizes (DL-409)", async ({
    page,
  }) => {
    await page.goto("/jobs/d1e00000-0000-4000-8000-000000000002");
    const panel = page.getByTestId("order-uploads");
    await expect(panel.getByText("A photo or PDF up to 5 MB.", { exact: false })).toBeVisible();
    await panel.locator('input[type="file"]').setInputFiles({
      name: "too-big.jpg",
      mimeType: "image/jpeg",
      buffer: photoOf(5.5),
    });
    await expect(panel.getByRole("alert")).toContainText("This file is 5.5 MB");
    await expect(panel.getByRole("alert")).toContainText("up to 5 MB");
    await expect(panel.getByText("too-big.jpg")).toHaveCount(0);
  });
});

test.describe("job photos on the job sheet", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("a 2.5 MB job photo reaches storage (job files were refused before, DL-406)", async ({
    page,
  }) => {
    await page.goto("/jobs/d1e00000-0000-4000-8000-000000000002");
    const panel = page.locator("section.jobs-panel", {
      has: page.getByRole("heading", { name: "Photos", exact: true }),
    });
    await panel.locator('input[type="file"]').setInputFiles({
      name: "door.jpg",
      mimeType: "image/jpeg",
      buffer: photoOf(2.5),
    });
    await panel.getByRole("button", { name: "Upload" }).click();
    // Other tests may add files to the same order at the same time, so look for this one by name.
    await expect(panel.locator(".jobs-files li", { hasText: "door.jpg" })).toHaveCount(1);
  });
});

test.describe("order uploads settings", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("orders and recurring orders each have their own toggles (DL-6113)", async ({ page }) => {
    await page.goto("/settings/uploads");
    const orders = page.getByTestId("upload-rule-one_off");
    await expect(orders.getByRole("switch", { name: "Ask for a photo or file" })).toHaveAttribute(
      "aria-checked",
      "true",
    );
    await expect(orders.getByRole("switch", { name: "Needed" })).toHaveAttribute(
      "aria-checked",
      "false",
    );
    await expect(orders.getByLabel("Largest file")).toHaveValue("5");
    await expect(orders.getByLabel("Most files on one order")).toBeVisible();
    await expect(
      page.getByTestId("upload-rule-recurring").getByRole("switch", {
        name: "Ask for a photo or file",
      }),
    ).toHaveAttribute("aria-checked", "false");
  });
});
