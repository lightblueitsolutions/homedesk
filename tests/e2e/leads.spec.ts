import { spawnSync } from "node:child_process";
import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";
import { staffWidths } from "./routes";

// A real lead on a real local Supabase: added through the form, called, and its call screen
// checked at every width (the empty list pages are covered by the route gates).
test.describe.configure({ mode: "serial" });

const randomMobile = () => `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;

test.describe("a branch manager works a lead", () => {
  test.use({ storageState: storageStateFor("staff") });

  // One lead flows through four steps. They are separate tests (run in order, serial mode) so
  // each step has its own time limit: on the slower CI machines the whole journey, with a page
  // load at each of the staff widths, ran past one 30-second limit (DL-2839). Every check is kept.
  const mobile = randomMobile();
  let leadUrl = "";

  test("add a lead and save an unanswered call", async ({ page }) => {
    await page.goto("/leads/new");
    await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(mobile);
    await page.getByRole("textbox", { name: "Name", exact: true }).fill("Browser Lead");
    const interestedIn = page.getByLabel("Interested in");
    const firstWorkspace = await interestedIn.locator("option").nth(1).getAttribute("value");
    await interestedIn.selectOption(firstWorkspace!);
    await page.getByRole("button", { name: "Add lead" }).click();
    await page.waitForURL(/\/leads\/[0-9a-f-]{36}$/);
    leadUrl = page.url();

    await page.getByRole("button", { name: "No answer" }).click();
    await page.getByRole("button", { name: "Save call" }).click();
    await expect(page.getByText("Call saved: No answer.")).toBeVisible();
    await expect(page.getByText("1 of 5 unanswered").first()).toBeVisible();
  });

  // The widths are checked in two halves, each a test of its own, for the same reason.
  const half = Math.ceil(staffWidths.length / 2);
  for (const [label, widths] of [
    ["narrower", staffWidths.slice(0, half)],
    ["wider", staffWidths.slice(half)],
  ] as const) {
    test(`the call screen stays inside the window at the ${label} staff widths`, async ({
      page,
    }) => {
      expect(leadUrl, "the lead from the first step").not.toBe("");
      for (const width of widths) {
        await page.setViewportSize({ width, height: 900 });
        await page.goto(leadUrl);
        const sideways = await page.evaluate(
          () => document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
        );
        expect(sideways, `sideways scroll at ${width}px`).toBe(false);
      }
    });
  }

  test("the lead is on My leads, and converting it links the new order", async ({ page }) => {
    expect(leadUrl, "the lead from the first step").not.toBe("");
    // Found on My leads (searched by number: the full-size import test adds 5,000 more leads).
    await page.goto("/leads");
    await page.getByRole("searchbox", { name: "Search", exact: true }).fill(mobile);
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

test.describe("a convert that cannot be linked", () => {
  test.use({ storageState: storageStateFor("staff") });

  // Review S1: the order is kept, and the person is told that the lead was not marked converted.
  test("changing the number on First entry saves the order and says the lead was not linked", async ({
    page,
  }) => {
    await page.goto("/leads/new");
    await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(randomMobile());
    await page.getByRole("textbox", { name: "Name", exact: true }).fill("Unlinked Lead");
    const interestedIn = page.getByLabel("Interested in");
    const firstWorkspace = await interestedIn.locator("option").nth(1).getAttribute("value");
    await interestedIn.selectOption(firstWorkspace!);
    await page.getByRole("button", { name: "Add lead" }).click();
    await page.waitForURL(/\/leads\/[0-9a-f-]{36}$/);
    const leadUrl = page.url();

    await page.getByRole("link", { name: "Interested: convert now" }).click();
    await page.waitForURL(/\/convert$/);
    await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(randomMobile());
    await page.getByRole("textbox", { name: "Name", exact: true }).fill("Someone Else");
    const address = page.getByRole("textbox", { name: "Address", exact: true });
    if (await address.isVisible()) {
      await address.fill("14 Lead Street");
      await page.getByRole("textbox", { name: "Pin code" }).fill("682001");
    }
    const typed = page.getByRole("button", { name: "Typed address only" });
    if (await typed.isVisible()) await typed.click();
    await page.getByRole("textbox", { name: "What is needed" }).fill("Different number");
    await page.getByRole("button", { name: "Save entry" }).click();
    await page.waitForURL(/\/leads\/[0-9a-f-]{36}\?unlinked=/);
    expect(page.url().startsWith(leadUrl)).toBe(true);
    await expect(page.locator(".leads-notice--warn")).toContainText(
      "The order was saved, but this was not marked as converted",
    );
    await expect(
      page.locator(".leads-notice--warn").getByRole("link", { name: "Open the job" }),
    ).toBeVisible();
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

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

test.describe("a manager imports a full-size lead file", () => {
  test.use({ storageState: storageStateFor("staff") });

  // Review B1: 5,000 rows with a notes column are well over 1 MB, more than one server request
  // takes. The screen sends them in parts and the whole file lands as one import. Malayalam notes
  // (3 bytes a letter) check that the parts are measured in bytes, not letters.
  const files = [
    { label: "English", note: "Asked about a home visit. ".repeat(8) },
    { label: "Malayalam", note: "വീട്ടിൽ വന്ന് പരിശോധന വേണം. ".repeat(14).slice(0, 400) },
  ];
  for (const f of files) {
    test(`5,000 rows with ${f.label} notes import in full, as one batch`, async ({ page }) => {
      test.setTimeout(180_000);
      const fileName = `full-size-${f.label}-${Date.now()}.csv`;
      const start = 6_000_000_000 + Math.floor(Math.random() * 3_000_000_000);
      const lines = ["Mobile,Name,Area,Pin code,Notes"];
      for (let i = 0; i < 5000; i += 1)
        lines.push(`${start + i},Lead ${i},Kakkanad,682030,${f.note}`);
      const body = Buffer.from(`${lines.join("\n")}\n`);
      expect(body.length).toBeGreaterThan(1024 * 1024);

      await page.goto("/leads/import");
      await page
        .getByLabel("File")
        .setInputFiles({ name: fileName, mimeType: "text/csv", buffer: body });
      await expect(page.getByText(`Match the columns of ${fileName} (5000 rows)`)).toBeVisible();
      // The importer is chosen to call the leads by default (review N2).
      await expect(page.getByRole("switch", { name: /Demo Manager/ })).toHaveAttribute(
        "aria-checked",
        "true",
      );
      await page.getByRole("button", { name: "Import 5000 leads" }).click();
      await expect(page.getByText("Import finished")).toBeVisible({ timeout: 150_000 });

      const made = sql(
        `select count(*) || ',' || count(distinct import_batch_id) || ',' || count(notes) from public.leads
         where campaign_name = '${fileName}'`,
      );
      expect(made).toBe("5000,1,5000");
    });
  }
});
