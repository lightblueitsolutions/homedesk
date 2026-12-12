import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 §2.3: the Super Admin adds a square company logo; it shows in the top bar for
// everyone in the company, a picture that is not square is refused, and the logo can be removed.
const SQUARE = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAGQAAABkCAIAAAD/gAIDAAAACXBIWXMAAAPoAAAD6AG1e1JrAAABFElEQVR4nO3WwQ1CAQzDUGb5S3onpmQFLihFelInsJw0r+ede76D8ELq+VoXsAKrXySGWYEVs9q+IzEMrJiVGPYvw1hnBVbMSgybl5HOCqyY1TxipkNgxazunwUfWDErMWxeRjorsGJW84iZDoEVs7p/FnxgxazEsHkZ6azAilnNI2Y6BFbM6v5Z8IEVsxLD5mWkswIrZjWPmOkQWDGr+2fBB1bMSgybl5HOCqyY1TxipkNgxazunwUfWDErMWxeRjorsGJW84iZDoEVs7p/FnxgxazEsHkZ6azAilnNI2Y6BFbM6v5Z8IEVsxLD5mWkswIrZjWPmOkQWDGr+2fBB1bMSgybl5HOCqyY1TxipkNgtTLrA+xfTBAMEeKbAAAAAElFTkSuQmCC",
  "base64",
);
const WIDE = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAHgAAABQCAIAAABd+SbeAAAACXBIWXMAAAPoAAAD6AG1e1JrAAABHklEQVR4nO3UQW0EARTD0MEyJM1pUZZAr918VU8KAsvx836y9+8hPCi/X1EN6IDuP72N0QHdXENGNwcnHd2cRgd0cw0Z3RycdHRzGh3QzTVkdHNw0tHNaXRAN9eQ0c3BSUc3p9EB3VxDRjcHJx3dnEYHdHMNGd0cnHR0cxod0M01ZHRzcNLRzWl0QDfXkNHNwUlHN6fRAd1cQ0Y3Bycd3ZxGB3RzDRndHJx0dHMaHdDNNWR0c3DS0c1pdEA315DRzcFJRzen0QHdXENGNwcnHd2cRgd0cw0Z3RycdHRzGh3QzTVkdHNw0tHNaXRAN9eQ0c3BSUc3p9EB3VxDRjcHJx3dnEYHdHMNGd0cnHR0cxod0M01ZHRzcNLRnOmv+wEaO1NCMb3zSAAAAABJRU5ErkJggg==",
  "base64",
);

test.describe.configure({ mode: "serial" });

test.describe("company logo", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("refuses a picture that is not square", async ({ page }) => {
    await page.goto("/settings/company");
    const panel = page.getByRole("region", { name: "Company logo" });
    await panel.locator('input[type="file"]').setInputFiles({
      name: "wide.png",
      mimeType: "image/png",
      buffer: WIDE,
    });
    await expect(panel.getByRole("alert")).toHaveText(
      "The logo must be square: the same width and height.",
    );
  });

  test("adds a square logo, shows it in the top bar, then removes it", async ({ page }) => {
    await page.goto("/settings/company");
    const panel = page.getByRole("region", { name: "Company logo" });
    await panel.locator('input[type="file"]').setInputFiles({
      name: "logo.png",
      mimeType: "image/png",
      buffer: SQUARE,
    });
    await expect(panel.getByRole("status")).toHaveText("Saved.");
    const top = page.locator(".app-user__logo");
    await expect(top).toBeVisible();
    const src = await top.getAttribute("src");
    expect(src).toMatch(/^\/api\/logo\?path=/);
    const res = await page.request.get(src!);
    expect(res.status()).toBe(200);
    expect(res.headers()["content-type"]).toBe("image/png");

    await panel.getByRole("button", { name: "Remove logo" }).click();
    await expect(page.locator(".app-user__logo")).toHaveCount(0);
    await expect(panel.getByText("No logo")).toBeVisible();
  });
});

test("a signed-out visitor cannot read a logo", async ({ browser }) => {
  const ctx = await browser.newContext({ storageState: { cookies: [], origins: [] } });
  const res = await ctx.request.get(
    "/api/logo?path=d1000000-0000-4000-8000-000000000000/company/AbCdEfGh1234.png",
    { maxRedirects: 0 },
  );
  expect([303, 307, 401, 404]).toContain(res.status());
  await ctx.close();
});
