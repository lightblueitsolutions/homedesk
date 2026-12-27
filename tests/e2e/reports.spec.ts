import { readFile } from "node:fs/promises";
import { expect, test, type Page } from "@playwright/test";
import { untilLive } from "./live";
import { storageStateFor } from "./people";

// The Reports page and real downloads, signed in for real (docs/reports.md). Which rows and columns
// each person gets is tested in full in the database (99_m5_*); here the screens show what it sent,
// and a file goes the whole way: asked for, made in the background, stored, checked and opened.

/** Presses Download, picks a kind of file and gives back what the browser received. */
async function download(page: Page, kind: "PDF" | "Excel" | "CSV") {
  const open = page.getByRole("button", { name: "Download", exact: true });
  await untilLive(open);
  await open.click();
  const got = page.waitForEvent("download", { timeout: 60_000 });
  await page.getByRole("button", { name: new RegExp(`^${kind}`) }).click();
  const file = await got;
  return { name: file.suggestedFilename(), body: await readFile(await file.path()) };
}

test.describe("Reports as the Owner", () => {
  test.use({ storageState: storageStateFor("owner") });

  test("one page lists every report by group and finds one by its words", async ({ page }) => {
    await page.goto("/reports");
    for (const group of ["Orders", "Money", "Leads", "Staff and drivers", "Points and offers"])
      await expect(page.getByRole("heading", { name: group, exact: true })).toBeVisible();
    // Reports that are not built yet are not shown.
    await expect(page.getByRole("main").getByText(/Appointment|Vehicle/)).toHaveCount(0);
    // The one on recurring orders came with that part of HomeDesk.
    await expect(page.getByRole("link", { name: /^Recurring orders/ })).toBeVisible();
    const search = page.getByLabel("Find a report");
    await untilLive(search);
    await search.fill("late");
    await expect(page.getByRole("link", { name: /Late orders/ })).toBeVisible();
    await expect(page.getByRole("link", { name: /Collections/ })).toHaveCount(0);
  });

  test("the daily order list becomes a real PDF, and stays in My files", async ({ page }) => {
    await page.goto("/today/sheet");
    const { name, body } = await download(page, "PDF");
    expect(name).toMatch(/\.pdf$/);
    expect(body.subarray(0, 5).toString()).toBe("%PDF-");
    await page.goto("/reports/files");
    await expect(page.getByText("Daily order list").first()).toBeVisible();
  });

  test("a report downloads as Excel and as CSV with the company, the days and the row count on top", async ({
    page,
  }) => {
    await page.goto("/reports/jobs_by_stage");
    const excel = await download(page, "Excel");
    expect(excel.name).toMatch(/\.xlsx$/);
    expect(excel.body.subarray(0, 2).toString()).toBe("PK");
    await page.goto("/reports/jobs_by_stage");
    const csv = await download(page, "CSV");
    const text = csv.body.toString("utf8");
    expect(text).toContain("Demo Healthcare");
    expect(text).toContain("Orders by stage");
    expect(text).toMatch(/^\d+ rows?$/m);
  });

  test("makes an own report, opens it and removes it", async ({ page }) => {
    const name = `Browser check ${Date.now()}`;
    await page.goto("/reports/own/new");
    const field = page.getByLabel("Name of the report");
    await untilLive(field);
    await field.fill(name);
    await page.getByRole("switch", { name: "Phone" }).click();
    await page.getByRole("button", { name: "Save report" }).click();
    await expect(page).toHaveURL(/\/reports\/own\/[0-9a-f-]{36}$/);
    await expect(page.getByRole("heading", { name, level: 1 })).toBeVisible();
    await expect(page.getByRole("columnheader", { name: "Order" })).toBeAttached();
    await expect(page.getByRole("columnheader", { name: "Phone" })).toHaveCount(0);
    await page.getByRole("link", { name: "Change report" }).click();
    const remove = page.getByRole("button", { name: "Remove report" });
    await untilLive(remove);
    await remove.click();
    await page.getByRole("dialog").getByRole("button", { name: "Remove report" }).click();
    await expect(page).toHaveURL(/\/reports$/);
    // Pages just left stay in the document, hidden, so only what is shown counts.
    await expect(page.getByRole("link", { name })).toHaveCount(0);
  });
});

test.describe("Reports as a branch manager", () => {
  test.use({ storageState: storageStateFor("staff") });

  test("reads reports but is not offered a download", async ({ page }) => {
    await page.goto("/reports/collections");
    await expect(page.getByRole("heading", { name: "Collections" })).toBeVisible();
    await expect(page.getByRole("button", { name: "Download", exact: true })).toHaveCount(0);
    await page.goto("/today/sheet");
    await expect(page.getByRole("button", { name: "Print", exact: true })).toBeVisible();
    await expect(page.getByRole("button", { name: "Download", exact: true })).toHaveCount(0);
  });

  test("a report that does not exist says so plainly", async ({ page }) => {
    await page.goto("/reports/not_a_report");
    await expect(page.getByText(/You may not open this report/)).toBeVisible();
  });
});

test.describe("Reports as a field person", () => {
  test.use({ storageState: storageStateFor("field") });

  test("has no Reports page", async ({ page }) => {
    await page.goto("/reports");
    await expect(page.getByRole("heading", { name: "Reports", exact: true })).toHaveCount(0);
  });
});
