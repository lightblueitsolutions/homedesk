import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 §22.5: a person whose role has AI Assistant set to No cannot open the AI
// Assistant settings, and a signed-out visitor to the connect page goes to the normal sign-in.
test.describe("as field", () => {
  test.use({ storageState: storageStateFor("field") });
  test("a role without AI Assistant is sent away from its settings", async ({ page }) => {
    await page.goto("/settings/ai-assistant");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).not.toBe("/settings/ai-assistant");
  });
});

test.describe("as nobody", () => {
  test.use({ storageState: storageStateFor("nobody") });
  test("the connect page asks a signed-out visitor to sign in first", async ({ page }) => {
    await page.goto("/connect-ai/allow");
    await page.waitForLoadState("networkidle");
    expect(new URL(page.url()).pathname).not.toBe("/connect-ai/allow");
  });
});
