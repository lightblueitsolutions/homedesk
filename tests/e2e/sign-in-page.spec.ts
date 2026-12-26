import { expect, test } from "@playwright/test";

// Sign-in page in the new layout (sign-in flow standard): same plain page after every sign-out,
// the list of OTP methods, the six OTP boxes, and no sideways scrolling at any width.
test.describe("sign-in page layout", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  for (const reason of ["idle", "signed_out", "ended", "locked", "company_paused"]) {
    test(`after a sign-out (${reason}) the page is the plain sign-in page`, async ({ page }) => {
      await page.goto(`/sign-in?reason=${reason}`);
      await expect(page.getByRole("heading", { level: 1 })).toHaveText("Welcome to HomeDesk");
      await expect(page.getByText("Secure sign-in")).toBeVisible();
      await expect(
        page.getByText(/signed out|session has ended|disabled|locked|paused/i),
      ).toHaveCount(0);
      await expect(page.locator("footer")).toHaveCount(0);
    });
  }

  for (const width of [360, 768, 1280]) {
    test(`the maker's credit shows once at ${width} px`, async ({ page }) => {
      await page.setViewportSize({ width, height: 800 });
      await page.goto("/sign-in");
      await expect(page.getByText("Built by LIGHT BLUE IT SOLUTIONS", { exact: true })).toHaveCount(
        1,
      );
      await expect(page.getByText("Built by LIGHT BLUE IT SOLUTIONS")).toBeVisible();
      expect(
        await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth),
      ).toBeLessThanOrEqual(0);
    });
  }

  test("sign in another way lists the OTP methods and the identify step", async ({ page }) => {
    await page.goto("/sign-in");
    await page.getByRole("button", { name: "Sign in another way" }).click();
    await expect(page.getByText("Choose how to get a one-time password (OTP).")).toBeVisible();
    await page.getByRole("button", { name: "Send an OTP via email" }).click();
    await page.getByRole("button", { name: "Send OTP" }).click();
    await expect(page.locator(".auth-error")).toHaveText(
      "Enter your username, email or mobile number.",
    );
    await page.getByRole("button", { name: "Other ways to sign in" }).click();
    await page.getByRole("button", { name: "Back to password" }).click();
    await expect(page.getByLabel("Password", { exact: true })).toBeVisible();
  });

  test("forgot password opens the same list with its own line", async ({ page }) => {
    await page.goto("/sign-in");
    await page.getByRole("button", { name: "Forgot password?" }).click();
    await expect(
      page.getByText(/Forgot your password\? Sign in with a one-time password/),
    ).toBeVisible();
  });

  test("the password can be shown and hidden", async ({ page }) => {
    await page.goto("/sign-in");
    const pw = page.getByLabel("Password", { exact: true });
    await expect(pw).toHaveAttribute("type", "password");
    await page.getByRole("button", { name: "Show" }).click();
    await expect(pw).toHaveAttribute("type", "text");
    await page.getByRole("button", { name: "Hide" }).click();
  });

  test("OTP boxes: paste fills all six and the 30 s countdown shows", async ({ page }) => {
    await page.route("**/api/auth/code-only/start", (r) =>
      r.fulfill({ status: 200, contentType: "application/json", body: '{"ok":true}' }),
    );
    await page.goto("/sign-in");
    await page.getByRole("button", { name: "Sign in another way" }).click();
    await page.getByRole("button", { name: "Send an OTP via email" }).click();
    await page.getByLabel("Enter your username, email or mobile number").fill("someone");
    await page.getByRole("button", { name: "Send OTP" }).click();
    await expect(page.getByRole("heading", { name: "Enter the OTP" })).toBeVisible();
    await expect(page.getByText(/Resend OTP in \d+ s/)).toBeVisible();
    const first = page.getByLabel("Digit 1 of 6");
    await first.focus();
    await page.evaluate(() => {
      const el = document.activeElement as HTMLInputElement;
      const dt = new DataTransfer();
      dt.setData("text", "123456");
      el.dispatchEvent(
        new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }),
      );
    });
    for (let i = 1; i <= 6; i++) {
      await expect(page.getByLabel(`Digit ${i} of 6`)).toHaveValue(String(i));
    }
    await page.getByRole("button", { name: "Back" }).click();
    await expect(page.getByRole("heading", { name: "Send an OTP via email" })).toBeVisible();
  });

  for (const width of [320, 390, 768, 1024, 1280, 1920]) {
    test(`no sideways scroll at ${width}px`, async ({ page }) => {
      await page.setViewportSize({ width, height: 900 });
      await page.goto("/sign-in");
      const w = await page.evaluate(() => [
        document.documentElement.scrollWidth,
        document.documentElement.clientWidth,
      ]);
      expect(w[0]).toBeLessThanOrEqual(w[1]!);
    });
  }
});
