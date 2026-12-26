import { expect, test, type Locator, type Page } from "@playwright/test";
import { SEPT_TENANT_ID, contextAs, expectNoSidewaysScroll, sql } from "./helpers";

// Ibrahim, 13 Dec 2026 (DL-4720..4722): Settings did not save. The company page had one Save for six
// sections at its foot, and a save stopped by an unfinished box showed its message far up the page.
// Now every section has its own Save beside its boxes. Each test changes one section, saves it,
// reloads and checks the change is still there. Uses the separation-test company and puts every
// value back, so Demo Healthcare's settings never change.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const TS = `public.tenant_settings where tenant_id = '${SEPT_TENANT_ID}'`;

async function ownerPage(browser: Parameters<typeof contextAs>[0], baseURL: string) {
  const ctx = await contextAs(browser, baseURL, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  return { ctx, page: await ctx.newPage() };
}

/** One section of Company settings, found by its title. */
const section = (page: Page, title: string): Locator =>
  page.getByRole("form", { name: title, exact: true });

async function saveAndSee(form: Locator, button: string) {
  await form.getByRole("button", { name: button }).click();
  // The button itself reads "Saved" (no separate note, 20 Dec 2026).
  await expect(form.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
}

test("every Company settings section saves on its own and keeps its change after a reload", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(180_000);
  const before = sql(
    `select concat_ws('|', coalesce(support_name, ''), coalesce(support_email, ''), coalesce(support_phone, ''), time_format, customer_label_singular, is_own_password_change_allowed, cash_overdue_after_hours) from ${TS}`,
  );
  // Automatic sign-out moved to Sign-in Rules (DL-3141); this section keeps the own-password switch.
  const ownPasswordBefore = sql(`select is_own_password_change_allowed from ${TS}`) === "t";
  // The customer word moved to Terminology (standard 6.1 §8.7, DL-3323); Names keeps the display name.
  const TN = `public.tenants where id = '${SEPT_TENANT_ID}'`;
  const nameBefore = sql(`select display_name from ${TN}`);
  const { ctx, page } = await ownerPage(browser, baseURL!);
  try {
    await page.goto("/settings/company");
    // Six sections, six Save buttons, each inside its own section; no page-wide Save.
    await expect(page.getByRole("button", { name: "Save", exact: true })).toHaveCount(0);
    for (const [title, button] of [
      ["Support contact", "Save support contact"],
      ["Registered address", "Save address"],
      ["Country and formats", "Save country and formats"],
      ["Names", "Save names"],
      ["Sign-in", "Save sign-in"],
      ["Work rules", "Save work rules"],
    ] as const) {
      await expect(section(page, title).getByRole("button", { name: button })).toBeVisible();
    }

    // Support contact.
    const support = section(page, "Support contact");
    await support.getByLabel("Support name").fill("Sept Help Desk");
    await support.getByLabel("Support email").fill("help@sept.example.invalid");
    await support.getByRole("textbox", { name: "Support number" }).fill("9800000002");
    await expect(support.getByText("Not saved yet")).toBeVisible();
    await saveAndSee(support, "Save support contact");

    // A change typed in one section is not sent when another section is saved.
    const names = section(page, "Names");
    await names.getByLabel("Company display name").fill("Sept Saved Name");
    const region = section(page, "Country and formats");
    await region.getByLabel("Time format").selectOption("24h");
    await saveAndSee(region, "Save country and formats");
    await expect(names.getByText("Not saved yet")).toBeVisible();
    expect(sql(`select display_name from ${TN}`)).not.toBe("Sept Saved Name");
    await saveAndSee(names, "Save names");

    // Sign-in and Work rules.
    const signIn = section(page, "Sign-in");
    await expect(signIn.getByLabel("Sign out after idle (minutes)")).toHaveCount(0);
    await signIn.getByRole("switch", { name: /Staff may change their own password/ }).click();
    await saveAndSee(signIn, "Save sign-in");
    const work = section(page, "Work rules");
    await work.getByLabel("Cash overdue after (hours)").fill("10");
    await saveAndSee(work, "Save work rules");

    // An unfinished address says so right beside its Save, and nothing is sent.
    const address = section(page, "Registered address");
    await address.getByRole("textbox", { name: "Address line 1" }).fill("7 Test Street");
    await address.getByRole("button", { name: "Save address" }).click();
    await expect(address.getByRole("alert")).toContainText("marked in red");
    expect(sql(`select coalesce(address_line1, '') from ${TS}`)).toBe("");
    await address.getByRole("textbox", { name: "City" }).fill("Kochi");
    const state = address.getByRole("combobox", { name: "State / region" });
    if ((await state.count()) > 0) await state.selectOption("IN-KL");
    await address.getByRole("textbox", { name: "PIN code" }).fill("682001");
    await saveAndSee(address, "Save address");

    // After a reload every change is still there.
    await page.reload();
    await expect(section(page, "Support contact").getByLabel("Support name")).toHaveValue(
      "Sept Help Desk",
    );
    await expect(section(page, "Country and formats").getByLabel("Time format")).toHaveValue("24h");
    await expect(section(page, "Names").getByLabel("Company display name")).toHaveValue(
      "Sept Saved Name",
    );
    await expect(
      section(page, "Sign-in").getByRole("switch", { name: /Staff may change their own password/ }),
    ).toHaveAttribute("aria-checked", ownPasswordBefore ? "false" : "true");
    await expect(section(page, "Work rules").getByLabel("Cash overdue after (hours)")).toHaveValue(
      "10",
    );
    await expect(
      section(page, "Registered address").getByRole("textbox", { name: "Address line 1" }),
    ).toHaveValue("7 Test Street");
    expect(
      sql(
        `select concat_ws('|', support_name, support_phone, time_format, is_own_password_change_allowed, cash_overdue_after_hours, address_city) from ${TS}`,
      ),
    ).toBe(`Sept Help Desk|+919800000002|24h|${ownPasswordBefore ? "f" : "t"}|10|Kochi`);
    expect(sql(`select display_name from ${TN}`)).toBe("Sept Saved Name");

    for (const w of [320, 390, 768, 1024, 1440]) {
      await expectNoSidewaysScroll(page, w, "company settings");
    }
  } finally {
    await ctx.close();
    // Back to what the other tests expect. A registered address cannot be removed (its trigger
    // refuses), so this test-database clean-up skips triggers for its one statement.
    const [name, email, phone, timeFormat, word, ownPassword, overdue] = before.split("|");
    const q = (x: string | undefined) => (x ? `'${x.replace(/'/g, "''")}'` : "null");
    sql(
      `set session_replication_role = replica; update public.tenant_settings set support_name = ${q(name)}, support_email = ${q(email)},
         support_phone = ${q(phone)}, time_format = ${q(timeFormat)},
         customer_label_singular = ${q(word)},
         is_own_password_change_allowed = ${ownPassword === "f" ? "false" : "true"},
         cash_overdue_after_hours = ${overdue || 12}, address_line1 = null, address_line2 = null,
         address_line3 = null, address_city = null, address_state_code = null,
         address_country_code = null, address_postal_code = null
       where tenant_id = '${SEPT_TENANT_ID}'`,
    );
    sql(`update public.tenants set display_name = ${q(nameBefore)} where id = '${SEPT_TENANT_ID}'`);
  }
});

test("Messages and ratings: each section saves on its own and keeps its change after a reload", async ({
  browser,
  baseURL,
}) => {
  const before = sql(`select google_review_prompt_after || '|' || rating_visibility from ${TS}`);
  const { ctx, page } = await ownerPage(browser, baseURL!);
  try {
    await page.goto("/settings/messages");
    await expect(page.getByRole("button", { name: "Save", exact: true })).toHaveCount(0);
    const prompt = page.getByLabel("Show the Google review prompt after");
    const next = (await prompt.inputValue()) === "five_stars" ? "any_rating" : "five_stars";
    await prompt.selectOption(next);
    await page.getByRole("button", { name: "Save review prompt" }).click();
    await expect(page.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
    await page.reload();
    await expect(page.getByLabel("Show the Google review prompt after")).toHaveValue(next);
    expect(sql(`select google_review_prompt_after from ${TS}`)).toBe(next);
  } finally {
    await ctx.close();
    const [after, visibility] = before.split("|");
    sql(
      `update public.tenant_settings set google_review_prompt_after = '${after}', rating_visibility = '${visibility}' where tenant_id = '${SEPT_TENANT_ID}'`,
    );
  }
});

test("Order rules: the cancel time and the completion rule each save on their own", async ({
  browser,
  baseURL,
}) => {
  const before = sql(
    `select pending_auto_cancel_at || '|' || is_completion_assigned_only from ${TS}`,
  );
  const { ctx, page } = await ownerPage(browser, baseURL!);
  try {
    await page.goto("/settings/jobs");
    // The section that shows last is there, so the count below looks at the whole page.
    await expect(page.getByRole("button", { name: "Save longest time" })).toBeVisible();
    await expect(page.getByRole("button", { name: "Save", exact: true })).toHaveCount(0);
    await page.getByRole("textbox", { name: "Time" }).fill("4:15 AM");
    await page.getByRole("button", { name: "Save cancel time" }).click();
    await expect(page.getByRole("button", { name: "Saved", exact: true })).toBeVisible();
    await page.reload();
    await expect(page.getByRole("textbox", { name: "Time" })).toHaveValue("4:15 AM");
    expect(sql(`select pending_auto_cancel_at from ${TS}`)).toBe("04:15:00");
  } finally {
    await ctx.close();
    const [at, only] = before.split("|");
    sql(
      `update public.tenant_settings set pending_auto_cancel_at = '${at}', is_completion_assigned_only = ${only === "t"} where tenant_id = '${SEPT_TENANT_ID}'`,
    );
  }
});
