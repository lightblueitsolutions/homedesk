import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Standard 6.1 §22 (DL-3920 to DL-3925): Role Master shows one AI item per role, "AI assistant
// (MCP)", and no AI permission rows; the person's own AI Assistant page shows the link to paste
// into an AI app only after they switch My AI access On (Off by default). A role without AI
// Assistant cannot open the AI Assistant settings, and a signed-out visitor to the connect page
// goes to the normal sign-in.
test.describe("as owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("Role Master shows one AI setting, off for a copied role", async ({ page }) => {
    // The demo company's "Delivery driver" role, a copy of Field Staff.
    await page.goto("/staff/roles/d1e00000-0000-4000-8000-000000000001");
    await expect(page.getByTestId("role-ai-assistant")).toHaveCount(1);
    await expect(page.getByText("AI assistant (MCP)", { exact: true })).toHaveCount(1);
    await expect(page.getByTestId("role-ai-switch").getByRole("switch")).toHaveAttribute(
      "aria-checked",
      "false",
    );
    await expect(page.getByText("View AI Assistant settings")).toHaveCount(0);
  });

  test("the AI Assistant page asks to switch on before showing the link", async ({ page }) => {
    await page.goto("/me/ai-assistant");
    await expect(page.getByTestId("ai-my-switch").getByRole("switch")).toHaveAttribute(
      "aria-checked",
      "false",
    );
    await expect(page.getByTestId("ai-switch-first")).toBeVisible();
    await expect(page.getByTestId("ai-connect-link")).toHaveCount(0);
  });

  test("Settings, AI Assistant has no company switch", async ({ page }) => {
    await page.goto("/settings/ai-assistant");
    await expect(page.getByTestId("ai-roles-note")).toBeVisible();
    await expect(page.getByTestId("ai-tenant-switch")).toHaveCount(0);
  });
});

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
