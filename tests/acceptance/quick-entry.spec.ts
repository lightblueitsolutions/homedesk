import { expect, test, type Page } from "@playwright/test";
import { W, contextAs, sql } from "./helpers";

// Quick Entry buttons added and changed in Settings the way an Owner does it (DL-5939). The buttons
// made here are switched off at the end.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const CENTRAL = "d1b00000-0000-4000-8000-000000000001";
const NORTH = "d1b00000-0000-4000-8000-000000000002";
const DESK = { width: 1440, height: 900 };
const tag = String(Date.now() % 100000);

type Browser = Parameters<typeof contextAs>[0];

async function open(browser: Browser, baseURL: string, who: string, size = DESK) {
  const ctx = await contextAs(browser, baseURL, who, { viewport: size });
  return { ctx, page: await ctx.newPage() };
}

/** Adds one button on Settings > Quick Entry the way an Owner does. */
async function addButton(
  page: Page,
  workspaceId: string,
  label: string,
  note: string,
  branches: { offered: string[]; not: string[] },
) {
  await page.goto("/settings/quick-entry");
  await page.getByRole("combobox", { name: "Workspace" }).selectOption(workspaceId);
  await page.getByRole("button", { name: "Add button" }).click();
  const form = page.getByRole("dialog");
  await form.getByRole("textbox", { name: "Label" }).fill(label);
  await form.getByRole("combobox", { name: "Icon" }).selectOption({ label: "Truck" });
  await form.getByRole("textbox", { name: "Pre-filled note" }).fill(note);
  for (const name of branches.offered)
    await expect(form.getByRole("switch", { name })).toBeVisible();
  for (const name of branches.not) await expect(form.getByRole("switch", { name })).toHaveCount(0);
  await form.getByRole("button", { name: "Save" }).click();
  await expect(form).toHaveCount(0);
  await expect(page.getByRole("cell", { name: label, exact: true })).toBeVisible();
}

const branchesOf = (label: string) =>
  sql(`select coalesce(string_agg(qb.branch_id::text, ',' order by qb.branch_id), '')
       from public.quick_entry_buttons b
       join public.quick_entry_button_branches qb on qb.button_id = b.id and qb.is_enabled
       where b.label = '${label}'`);

const shop = `Shop ${tag}`;
const lab = `Round ${tag}`;

// Also before the run: a run that was cut off leaves its buttons on, and three are the limit.
const switchOff = () => {
  sql(
    `update public.quick_entry_buttons set is_active = false where label ~ '^(Shop|Round) [0-9]+$'`,
  );
};
test.beforeAll(switchOff);
test.afterAll(switchOff);

test("Settings saves a button once, for the branches that offer its workspace", async ({
  browser,
  baseURL,
}) => {
  const { ctx, page } = await open(browser, baseURL!, "demo.owner");
  try {
    // North does not offer Pharmacy delivery, so it is not listed and cannot stop the save.
    await addButton(page, W.pharmacy, shop, "Bring the usual items.", {
      offered: ["Central Clinic"],
      not: ["North Collection Centre"],
    });
    expect(sql(`select count(*) from public.quick_entry_buttons where label = '${shop}'`)).toBe(
      "1",
    );
    expect(branchesOf(shop)).toBe(CENTRAL);
    // Lab sample collection is offered in both.
    await addButton(page, W.lab, lab, "", {
      offered: ["Central Clinic", "North Collection Centre"],
      not: [],
    });
    expect(branchesOf(lab)).toBe(`${CENTRAL},${NORTH}`);
    // A change keeps, after a reload too.
    await page.getByRole("row", { name: lab }).getByRole("button", { name: "Edit" }).click();
    const form = page.getByRole("dialog");
    await expect(form.getByRole("switch", { name: "North Collection Centre" })).toBeVisible();
    await form.getByRole("combobox", { name: "Colour" }).selectOption({ label: "Red" });
    await form.getByRole("button", { name: "Save" }).click();
    await expect(form).toHaveCount(0);
    await page.reload();
    await page.getByRole("combobox", { name: "Workspace" }).selectOption(W.lab);
    await expect(page.getByRole("row", { name: lab })).toContainText("Red");
  } finally {
    await ctx.close();
  }
});
