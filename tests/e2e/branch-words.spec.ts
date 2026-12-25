import { expect, test, type Page } from "@playwright/test";
import { signIn } from "./people";

// Standard v4.1 step 7 (§3.2-3.6, DL-2760 to DL-2771), signed in for real. Uses the second
// (separation test) company, so changing its words cannot change what other tests read. The rules
// themselves are tested in full in the database (99_std_branch_fields).

test.describe.configure({ mode: "serial" });

const B_BRANCH = "e2b00000-0000-4000-8000-000000000001";

async function signInPage(page: Page, baseURL: string, username: string) {
  const jar = await signIn(baseURL, username);
  await page.context().addCookies((await jar.storageState()).cookies);
  await jar.dispose();
}

test("the Owner's word for a branch reaches every screen, also another person's open one", async ({
  browser,
  baseURL,
}) => {
  const owner = await (await browser.newContext()).newPage();
  const manager = await (await browser.newContext()).newPage();
  await signInPage(owner, baseURL!, "sept.owner");
  await signInPage(manager, baseURL!, "sept.manager");
  try {
    await manager.goto("/branches");
    await expect(manager.getByRole("heading", { name: "Branches", exact: true })).toBeVisible();
    await owner.goto("/settings/company");
    const panel = owner.getByRole("region", { name: /words and IDs/ });
    await expect(panel).toBeVisible();
    await panel.getByLabel(/^Word for a /).selectOption("Store");
    await panel.getByLabel("Word for the person who heads one").selectOption("Store manager");
    await panel.getByRole("button", { name: "Save words" }).click();
    await expect(owner.getByRole("status")).toContainText("Saved");

    // The Owner's own screens use the new word at once.
    await owner.goto("/branches");
    await expect(owner.getByRole("heading", { name: "Stores", exact: true })).toBeVisible();
    await expect(owner.getByRole("link", { name: "Add store" })).toBeVisible();
    await expect(owner).toHaveTitle(/^Stores · /);

    // Another person's open screen changes without a reload: it checks when it comes back into view.
    await manager.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    await expect(manager.getByRole("heading", { name: "Stores", exact: true })).toBeVisible({
      timeout: 15_000,
    });
  } finally {
    // Back to the word the other tests expect.
    await owner.goto("/settings/company");
    const panel = owner.getByRole("region", { name: /words and IDs/ });
    await panel.getByLabel(/^Word for a /).selectOption("Branch");
    await panel.getByLabel("Word for the person who heads one").selectOption("Branch head");
    await panel.getByRole("button", { name: "Save words" }).click();
    await expect(owner.getByRole("status")).toContainText("Saved");
    await owner.context().close();
    await manager.context().close();
  }
});

test("a branch gets its ID, contact email, head and own formats", async ({ page, baseURL }) => {
  await signInPage(page, baseURL!, "sept.owner");
  await page.goto(`/branches/${B_BRANCH}`);
  await expect(page.getByLabel("Branch ID")).toHaveValue(/^\d{3}$/);
  await page.getByLabel("Contact email").fill("test.branch@example.invalid");
  await page.getByLabel("Branch head").selectOption({ label: "Test Owner" });
  // A branch saved before structured addresses (standard 12.5, DL-2703) is asked for its city,
  // and its state where the country has a list, on its next save.
  const address = page.getByTestId("address-form");
  const city = address.getByRole("textbox", { name: "City" });
  if ((await city.inputValue()) === "") await city.fill("Kochi");
  const state = address.getByRole("combobox", { name: "State / region" });
  if ((await state.count()) > 0 && (await state.inputValue()) === "")
    await state.selectOption({ index: 1 });
  await page.getByRole("button", { name: "Save", exact: true }).click();
  await expect(page.getByRole("button", { name: "Saved", exact: true })).toBeVisible();

  const formats = page.getByRole("region", { name: "Formats" });
  await formats.getByRole("switch", { name: "This branch uses a different format" }).click();
  // Every field starts as the company's, shown as inherited.
  await expect(formats.getByLabel("Date format")).toHaveValue("");
  await expect(
    formats
      .getByText(/Inherited from company/)
      .filter({ visible: true })
      .first(),
  ).toBeVisible();
  await formats.getByLabel("Date format").selectOption("DD.MM.YYYY");
  await formats.getByRole("button", { name: "Save formats" }).click();
  await expect(formats.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
  await page.reload();
  await expect(page.getByRole("region", { name: "Formats" }).getByLabel("Date format")).toHaveValue(
    "DD.MM.YYYY",
  );

  // Back to the company's formats for the other tests.
  const again = page.getByRole("region", { name: "Formats" });
  await again.getByRole("button", { name: "Reset to company default" }).click();
  await again.getByRole("switch", { name: "This branch uses a different format" }).click();
  await again.getByRole("button", { name: "Save formats" }).click();
  await expect(again.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
});

test("the words route answers only a signed-in person", async ({ baseURL, request }) => {
  const res = await request.get(`${baseURL}/api/me/words`);
  expect(res.status()).toBe(401);
});
