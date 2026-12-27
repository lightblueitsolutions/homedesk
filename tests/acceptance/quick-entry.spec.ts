import { expect, test, type Locator, type Page } from "@playwright/test";
import { W, contextAs, freshMobile, sql } from "./helpers";

// Quick Entry buttons from start to end: added in Settings, then used from every place that shows
// them (DL-5939, DL-5940). The buttons made here are switched off at the end; orders stay.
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

/** Opens a button's small form. A press before the page runs is kept, so one click is enough. */
async function press(page: Page, button: Locator, label: string): Promise<Locator> {
  await button.click();
  const form = page.getByRole("dialog").filter({ hasText: label });
  await expect(form).toBeVisible();
  return form;
}

/** Waits for "PD-000123 added." and reads the saved order back from the database. */
async function savedOrder(page: Page) {
  const note = page.getByText(/^\S+ added\.$/).last();
  await expect(note).toBeVisible();
  const number = (await note.innerText()).replace(/ added\.$/, "");
  const [workspace, branch, needs, source, phone, pending, button, name] = sql(
    `select j.workspace_id, j.branch_id, j.needs_text, j.order_source, coalesce(c.mobile, ''),
            j.is_number_pending, b.label, c.name
     from public.jobs j join public.quick_entry_buttons b on b.id = j.quick_entry_button_id
     left join public.customers c on c.id = j.customer_id where j.job_number = '${number}'
     order by j.created_at desc limit 1`,
  ).split("|");
  return { workspace, branch, needs, source, phone, pending, button, name };
}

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

test("every button in the top bar saves an order", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  for (const who of ["demo.reception", "demo.field1", "sept.owner"]) {
    const { ctx, page } = await open(browser, baseURL!, who);
    try {
      await page.goto("/");
      const bar = page.getByRole("group", { name: "Quick Entry" });
      await expect(bar).toBeVisible();
      const names = await bar
        .getByRole("button")
        .evaluateAll((all) => all.map((b) => b.getAttribute("aria-label") ?? ""));
      if (who === "demo.reception") {
        expect(names).toContain(`${shop} (Pharmacy delivery)`);
        expect(names).toContain(`${lab} (Lab sample collection)`);
      }
      for (const name of names) {
        const label = name.replace(/ \([^)]*\)$/, "");
        const mobile = freshMobile();
        const form = await press(page, bar.getByRole("button", { name }), label);
        await form.getByRole("textbox", { name: "Mobile" }).fill(mobile);
        const where = form.getByRole("combobox", { name: "Branch" });
        if (await where.isVisible()) await where.selectOption({ index: 1 });
        await form.getByRole("button", { name: "Add", exact: true }).click();
        await expect(form, `${who}: ${name}`).toHaveCount(0);
        const order = await savedOrder(page);
        expect(order.button).toBe(label);
        expect(order.source).toBe("quick_entry");
        // A number nobody had yet: the mobile alone is enough (DL-5940).
        expect(order.phone).toBe(`+91${mobile}`);
        expect(order.name).toMatch(/^New \S/);
        if (label === shop) {
          expect(order.workspace).toBe(W.pharmacy);
          expect(order.needs).toBe("Bring the usual items.");
        }
        // No note: the order says what the button says.
        if (label === lab) expect(order.needs).toBe(lab);
        await page.reload();
      }
    } finally {
      await ctx.close();
    }
  }
});

test("a button offered in two branches asks which one", async ({ browser, baseURL }) => {
  const { ctx, page } = await open(browser, baseURL!, "demo.owner");
  try {
    await page.goto("/customers");
    const bar = page.getByRole("group", { name: "Quick Entry" });
    const form = await press(page, bar.getByRole("button", { name: new RegExp(lab) }), lab);
    await form.getByRole("textbox", { name: "Mobile" }).fill(freshMobile());
    await form.getByRole("button", { name: "Add", exact: true }).click();
    await expect(form.getByRole("alert")).toBeVisible();
    await form.getByRole("combobox", { name: "Branch" }).selectOption(NORTH);
    await form.getByRole("button", { name: "Add", exact: true }).click();
    await expect(form).toHaveCount(0);
    expect((await savedOrder(page)).branch).toBe(NORTH);
  } finally {
    await ctx.close();
  }
});

test("the workspace page's button saves without a number, and asks before a double", async ({
  browser,
  baseURL,
}) => {
  const { ctx, page } = await open(browser, baseURL!, "demo.reception");
  try {
    await page.goto(`/jobs?w=${W.pharmacy}`);
    const button = page.getByRole("main").getByRole("button", { name: shop, exact: true });
    let form = await press(page, button, shop);
    await form.getByRole("switch", { name: /Mobile number pending/ }).click();
    await form.getByRole("textbox", { name: "Name" }).fill(`Walk-in ${tag}`);
    await form.getByRole("button", { name: "Add", exact: true }).click();
    await expect(form).toHaveCount(0);
    expect(await savedOrder(page)).toMatchObject({
      pending: "t",
      button: shop,
      branch: CENTRAL,
      name: `Walk-in ${tag}`,
    });

    const mobile = freshMobile();
    const count = () =>
      Number(
        sql(`select count(*) from public.jobs j join public.customers c on c.id = j.customer_id
             where c.mobile = '+91${mobile}'`),
      );
    form = await press(page, button, shop);
    await form.getByRole("textbox", { name: "Mobile" }).fill(mobile);
    await form.getByRole("button", { name: "Add", exact: true }).click();
    await expect(form).toHaveCount(0);
    expect(count()).toBe(1);
    form = await press(page, button, shop);
    await form.getByRole("textbox", { name: "Mobile" }).fill(mobile);
    await form.getByRole("button", { name: "Add", exact: true }).click();
    const warning = form.getByRole("alert").filter({ hasText: "Possible duplicate" });
    await expect(warning).toBeVisible();
    expect(count()).toBe(1);
    await warning.getByRole("textbox").fill("Second bag");
    await warning.getByRole("button", { name: /continue/i }).click();
    await expect(form).toHaveCount(0);
    expect(count()).toBe(2);
  } finally {
    await ctx.close();
  }
});

test("on a phone with more than two buttons, the list saves an order", async ({
  browser,
  baseURL,
}) => {
  const { ctx, page } = await open(browser, baseURL!, "demo.field1", { width: 390, height: 844 });
  try {
    await page.goto("/");
    await page.getByRole("button", { name: "Quick Entry", exact: true }).click();
    const form = await press(page, page.getByRole("button", { name: `${shop} Pharmacy` }), shop);
    const mobile = freshMobile();
    await form.getByRole("textbox", { name: "Mobile" }).fill(mobile);
    await form.getByRole("button", { name: "Add", exact: true }).click();
    await expect(form).toHaveCount(0);
    expect(await savedOrder(page)).toMatchObject({ button: shop, phone: `+91${mobile}` });
  } finally {
    await ctx.close();
  }
});
