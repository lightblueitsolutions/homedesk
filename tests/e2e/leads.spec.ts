import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";
import { staffWidths } from "./routes";

// A real lead on a real local Supabase: added through the form, called, and its call screen
// checked at every width (the empty list pages are covered by the route gates).
test.describe.configure({ mode: "serial" });

const randomMobile = () => `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;

test.describe("a branch manager works a lead", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("add a lead, save an unanswered call, and see it on My leads and the call screen", async ({
    page,
  }) => {
    const mobile = randomMobile();
    await page.goto("/leads/new");
    await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(mobile);
    await page.getByRole("textbox", { name: "Name", exact: true }).fill("Browser Lead");
    const interestedIn = page.getByLabel("Interested in");
    const firstWorkspace = await interestedIn.locator("option").nth(1).getAttribute("value");
    await interestedIn.selectOption(firstWorkspace!);
    await page.getByRole("button", { name: "Add lead" }).click();
    await page.waitForURL(/\/leads\/[0-9a-f-]{36}$/);
    const leadUrl = page.url();

    await page.getByRole("button", { name: "No answer" }).click();
    await page.getByRole("button", { name: "Save call" }).click();
    await expect(page.getByText("Call saved: No answer.")).toBeVisible();
    await expect(page.getByText("1 of 5 unanswered").first()).toBeVisible();

    // The call screen stays inside the window at every staff width.
    for (const width of staffWidths) {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(leadUrl);
      const sideways = await page.evaluate(
        () => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
      );
      expect(sideways, `sideways scroll at ${width}px`).toBe(false);
    }

    await page.goto("/leads");
    await expect(page.getByText("Browser Lead").first()).toBeVisible();

    // Interested: convert now opens First entry with the lead filled in; saving it links the
    // new job to the lead and closes the lead as Converted.
    await page.goto(leadUrl);
    await page.getByRole("link", { name: "Interested: convert now" }).click();
    await page.waitForURL(/\/convert$/);
    await expect(page.getByRole("textbox", { name: "Mobile", exact: true })).not.toHaveValue("");
    await expect(page.getByRole("textbox", { name: "Name", exact: true })).toHaveValue(
      "Browser Lead",
    );
    const address = page.getByRole("textbox", { name: "Address", exact: true });
    if (await address.isVisible()) {
      await address.fill("12 Lead Street");
      await page.getByRole("textbox", { name: "Pin code" }).fill("682001");
    }
    const typed = page.getByRole("button", { name: "Typed address only" });
    if (await typed.isVisible()) await typed.click();
    await page
      .getByRole("textbox", { name: "What is needed" })
      .fill("Lead converted in the browser");
    await page.getByRole("button", { name: "Save entry" }).click();
    await page.waitForURL(/\/jobs\/[0-9a-f-]{36}/);
    await page.goto(leadUrl);
    await expect(page.getByText(/Converted to job/).first()).toBeVisible();
  });
});

test.describe("field staff", () => {
  test.use({ storageState: storageStateFor("field") });

  test("field staff without the lead permissions cannot open the leads screens", async ({
    page,
  }) => {
    await page.goto("/leads/all");
    await expect(page).not.toHaveURL(/\/leads\/all$/);
  });
});
