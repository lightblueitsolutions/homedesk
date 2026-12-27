import { expect, test } from "@playwright/test";
import { contextAs, sql } from "./helpers";

// Standard v4.1 step 4 (DL-2340..DL-2347): the Owner gives the support contact and formats on
// Company settings; every staff member then finds the contact in the help menu, on the desk and on
// the phone. Changes company data, so it runs with the acceptance project.

const DEMO = "d1000000-0000-4000-8000-000000000000";

test.describe("company profile and regional settings", () => {
  test("the Owner adds the support contact and formats; staff see it in the help menu", async ({
    browser,
    baseURL,
  }) => {
    const owner = await contextAs(browser, baseURL!, "demo.owner");
    const page = await owner.newPage();
    await page.goto("/settings/company");
    await expect(page.getByRole("heading", { name: "Support contact" })).toBeVisible();
    // The people who run the company, read from the database (DL-5866).
    const owner1 = sql(
      `select full_name from public.staff_profiles where tenant_id = '${DEMO}' and username = 'demo.owner'`,
    );
    await expect(page.getByRole("list", { name: "Super Admins" })).toContainText(owner1);
    await expect(page.getByRole("button", { name: "Copy Organisation ID" })).toBeVisible();

    // Required: a save without the support contact is refused with a plain message.
    if (
      !sql(
        `select coalesce(support_name, '') from public.tenant_settings where tenant_id = '${DEMO}'`,
      )
    ) {
      // A tap before the app runs does nothing, so wait for it (the check itself is unchanged).
      await expect(page.locator(".app-main[data-running]")).toHaveCount(1);
      await page.getByRole("button", { name: "Save support contact" }).click();
      await expect(page.locator(".adm-errors")).toContainText("support name");
    }

    await page.getByLabel("Support name").fill("Demo Help Desk");
    await page.getByLabel("Support email").fill("help@demo-healthcare.test");
    await page.getByRole("textbox", { name: "Support number" }).fill("9800000001");
    // Each section has its own Save, right below its boxes (DL-4720).
    // The Save button itself reads "Saved" once the server has saved (DL-5140).
    await page.getByRole("button", { name: "Save support contact" }).click();
    await expect(
      page
        .getByRole("form", { name: "Support contact", exact: true })
        .getByRole("button", { name: "Saved", exact: true }),
    ).toBeVisible();
    await page.getByLabel("State or region").selectOption("IN-KL");
    await page.getByLabel("Time format").selectOption("24h");
    await expect(page.getByText(/Example: .*1,00,000\.00/)).toBeVisible();
    await page.getByRole("button", { name: "Save country and formats" }).click();
    await expect(
      page
        .getByRole("form", { name: "Country and formats", exact: true })
        .getByRole("button", { name: "Saved", exact: true }),
    ).toBeVisible();
    expect(
      sql(
        `select support_name || '|' || support_phone || '|' || state_code || '|' || time_format from public.tenant_settings where tenant_id = '${DEMO}'`,
      ),
    ).toBe("Demo Help Desk|+919800000001|IN-KL|24h");

    // The help menu on the desk.
    await page.goto("/");
    await page.getByRole("button", { name: "Help" }).click();
    await expect(page.getByRole("link", { name: "help@demo-healthcare.test" })).toHaveAttribute(
      "href",
      "mailto:help@demo-healthcare.test",
    );
    await expect(page.getByRole("link", { name: "+919800000001" })).toHaveAttribute(
      "href",
      "tel:+919800000001",
    );
    await page.keyboard.press("Escape");
    await expect(page.getByRole("link", { name: "help@demo-healthcare.test" })).toBeHidden();
    await owner.close();

    // A field person on the phone sees the same contact.
    const field = await contextAs(browser, baseURL!, "demo.field1", {
      viewport: { width: 390, height: 844 },
      hasTouch: true,
    });
    const phone = await field.newPage();
    await phone.goto("/field");
    await phone.getByRole("button", { name: "Help" }).click();
    await expect(phone.getByText("Demo Help Desk")).toBeVisible();
    const width = await phone.evaluate(() => document.documentElement.scrollWidth);
    expect(width).toBeLessThanOrEqual(390);
    // The panel stays fully on screen, also on the narrowest phone (review B1).
    for (const w of [320, 390]) {
      await phone.setViewportSize({ width: w, height: 800 });
      const box = await phone.locator(".app-help__panel").boundingBox();
      expect(box).not.toBeNull();
      expect(box!.x).toBeGreaterThanOrEqual(0);
      expect(box!.x + box!.width).toBeLessThanOrEqual(w);
    }
    await field.close();

    // Nobody else's company changed.
    expect(
      sql(
        `select count(*) from public.tenant_settings where tenant_id <> '${DEMO}' and support_name = 'Demo Help Desk'`,
      ),
    ).toBe("0");
  });
});
