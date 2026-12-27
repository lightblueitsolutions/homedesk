import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { untilLive } from "./live";
import { storageStateFor, testPassword } from "./people";

// The full company download, the whole way: proof, made in the background, stored privately,
// opened (docs/reports.md section 6). What goes in is tested in the database (99_m10_*).

/** The names in a zip, from its list of contents at the end. */
function names(zip: Buffer): string[] {
  const out: string[] = [];
  const end = zip.lastIndexOf(Buffer.from([0x50, 0x4b, 5, 6]));
  let at = zip.readUInt32LE(end + 16);
  for (let n = zip.readUInt16LE(end + 10); n > 0; n--) {
    const length = zip.readUInt16LE(at + 28);
    out.push(zip.subarray(at + 46, at + 46 + length).toString("utf8"));
    at += 46 + length + zip.readUInt16LE(at + 30) + zip.readUInt16LE(at + 32);
  }
  return out;
}

test.describe("Full company download as the Super Admin", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("is found from the Subscription page, needs the password, and gives real zips", async ({
    page,
  }) => {
    test.setTimeout(180_000);
    await page.goto("/settings/subscription");
    await page.getByRole("link", { name: "Download all company data" }).click();
    await expect(page).toHaveURL(/\/export$/);
    const again = page.getByRole("button", { name: "Make a new download" });
    const password = page.getByLabel("Your password", { exact: true });
    // A second run of this test finds the download of the first one.
    await expect(again.or(password)).toBeVisible();
    if (await again.isVisible()) {
      await untilLive(again);
      await again.click();
    }
    await untilLive(password);
    await password.fill("not the password");
    await page.getByRole("button", { name: "Make the download" }).click();
    await expect(page.getByRole("alert").first()).toContainText("That is not right");

    const make = page.getByRole("button", { name: "Make the download" });
    const ready = page.getByRole("heading", { name: "Your download is ready" });
    const ended = page.getByText("The last download has ended.");
    // A download ends at once when a customer is removed, and another test may do that meanwhile.
    for (let tries = 0; tries < 3; tries += 1) {
      await password.fill(testPassword());
      await make.click();
      await expect(page.getByText("Your download is being made")).toBeVisible();
      await expect(ready.or(ended)).toBeVisible({ timeout: 60_000 });
      if (await ready.isVisible()) break;
    }
    await expect(ready).toBeVisible();
    const got = page.waitForEvent("download", { timeout: 60_000 });
    await page.getByRole("button", { name: "Download zip 1", exact: true }).click();
    const file = await got;
    expect(file.suggestedFilename()).toMatch(/^homedesk-demo-healthcare.*\.zip$/);
    const inside = names(await readFile(await file.path()));
    // The lists carry the company's own word for a customer.
    const lists = inside.map((n) => n.split("/").at(-1));
    expect(lists).toEqual(
      expect.arrayContaining(["Orders.csv", "Patients.csv", "Payments.csv", "Activity log.csv"]),
    );
    // Never in it: passwords, codes, the console's own tables.
    expect(inside.join("\n")).not.toMatch(
      /credential|password|sign.in code|product (admin|identity)|subscription/i,
    );
  });
});

test.describe("Full company download as anybody else", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("a Manager gets neither the page nor the data", async ({ page }) => {
    await page.goto("/export");
    await expect(page).not.toHaveURL(/\/export/);
    expect((await page.request.get("/api/export/company")).status()).toBe(403);
  });
});
