import { expect, test } from "@playwright/test";
import { contextAs, expectNoSidewaysScroll, sql } from "./helpers";

// Standard v4.1 step 6 (DL-2700..DL-2710): one shared address form on branches, customers and
// Company settings. Changes branch data, so it runs with the acceptance project.

const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const WIDTHS = [320, 375, 768, 1024, 1280, 1440, 1920];

test.describe("structured addresses", () => {
  test("the Owner gives a branch its address parts; the form follows the country", async ({
    browser,
    baseURL,
  }) => {
    // Back to the seeded one-line shape (an older writer's save), so the run can repeat.
    sql(
      `update public.branches set address = '12 Demo Road, Kochi', pin_code = '682001' where id = '${BRANCH}'`,
    );
    const owner = await contextAs(browser, baseURL!, "demo.owner");
    const page = await owner.newPage();
    await page.goto(`/branches/${BRANCH}`);
    // An older branch: the whole old address is line 1 and the form asks for the city.
    await expect(page.getByText("Saved before addresses had separate parts")).toBeVisible();
    for (const w of WIDTHS) await expectNoSidewaysScroll(page, w, "branch address");
    await page.setViewportSize({ width: 1280, height: 900 });

    const form = page.getByTestId("address-form");
    const country = form.getByRole("combobox", { name: "Country" });
    const state = form.getByRole("combobox", { name: "State / region" });
    await expect(form.getByRole("textbox", { name: "PIN code" })).toBeVisible();
    // Changing the country clears the state and loads the new country's list and postal word.
    await country.selectOption("US");
    await expect(form.getByRole("textbox", { name: "ZIP code" })).toBeVisible();
    await expect(state).toHaveValue("");
    await expect(state.locator("option", { hasText: "New York" })).toHaveCount(1);
    await country.selectOption("AE");
    await expect(form.getByText("This country does not use postal codes.")).toBeVisible();
    await country.selectOption("IN");

    await form.getByRole("textbox", { name: "Address line 1" }).fill("12 Demo Road");
    await form.getByRole("button", { name: "Add line" }).click();
    await form.getByRole("textbox", { name: "Address line 3" }).fill("Ground floor");
    await form.getByRole("textbox", { name: "City" }).fill("");
    await form.getByRole("textbox", { name: "PIN code" }).fill("68200");
    await page.getByRole("button", { name: "Save" }).first().click();
    // The form says what is wrong beside the field, before anything is sent.
    await expect(form.getByText("Give the city, up to 80 characters.")).toBeVisible();
    await expect(form.getByText(/Give the PIN code in this country's form/)).toBeVisible();

    await form.getByRole("textbox", { name: "City" }).fill("Kochi");
    await state.selectOption({ label: "Kerala" });
    await form.getByRole("textbox", { name: "PIN code" }).fill("682 001");
    await page.getByRole("button", { name: "Save" }).first().click();
    await expect
      .poll(() =>
        sql(`select address || '|' || pin_code from public.branches where id = '${BRANCH}'`),
      )
      .toBe("12 Demo Road, Ground floor, Kochi, Kerala|682001");
    await owner.close();
  });

  test("customer address and Company settings use the same form at every width", async ({
    browser,
    baseURL,
  }) => {
    const owner = await contextAs(browser, baseURL!, "demo.owner");
    const page = await owner.newPage();
    await page.goto("/settings/company");
    await expect(page.getByRole("heading", { name: "Registered address" })).toBeVisible();
    await expect(page.getByTestId("address-form")).toBeVisible();
    for (const w of WIDTHS) await expectNoSidewaysScroll(page, w, "company settings");

    await page.setViewportSize({ width: 1280, height: 900 });
    await page.goto("/customers/d1d00000-0000-4000-8000-000000000001");
    // A new-lead alert in the top bar may cover the tabs; the click is sent to the control itself.
    await page.getByRole("tab", { name: /Addresses/ }).dispatchEvent("click");
    await page.getByRole("button", { name: "Add address" }).dispatchEvent("click");
    await expect(page.getByTestId("address-form")).toBeVisible();
    for (const w of WIDTHS) await expectNoSidewaysScroll(page, w, "customer address");
    // Toggles only: no checkbox anywhere on the form.
    expect(await page.locator('input[type="checkbox"]').count()).toBe(0);
    await owner.close();
  });
});
