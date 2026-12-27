import { randomBytes, randomUUID } from "node:crypto";
import { expect, test, type Browser, type Page } from "@playwright/test";
import { hotp, stepAt } from "../../src/core/auth/totp";
import { testPassword } from "../e2e/people";
import { contextAs, freshMobile, phone, sql } from "./helpers";

// Standard 8.1 §5.7 (DL-5943): a role becomes Mandatory while people are at work. It has a company
// of its own, because "Now" asks everyone in the role for the second check at once.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const desk = { viewport: { width: 1280, height: 860 } };
const company = randomUUID();
const tag = company.slice(0, 8);
const name = { owner: `grace.o.${tag}`, manager: `grace.m.${tag}`, field: `grace.f.${tag}` };
const role = (base: string) =>
  sql(`select id from public.roles where tenant_id = '${company}' and base_key = '${base}'`);

/** A sign-in that Supabase Auth knows, with the test password, for one person of the company. */
async function person(username: string, base: string, branch: string): Promise<void> {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY ?? "";
  const res = await fetch(`${process.env.NEXT_PUBLIC_SUPABASE_URL}/auth/v1/admin/users`, {
    method: "POST",
    headers: { apikey: key, authorization: `Bearer ${key}`, "content-type": "application/json" },
    body: JSON.stringify({
      email: `s.${randomBytes(16).toString("hex")}@login.homedesk.invalid`,
      password: randomBytes(32).toString("base64url"),
      email_confirm: true,
    }),
  });
  const { id: user } = (await res.json()) as { id?: string };
  if (!user) throw new Error(`No sign-in was made: ${res.status}`);
  const staff = randomUUID();
  sql(
    `insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
     values ('${staff}', '${company}', 'Test ${base.replace("_", " ")}', '${username}', '${freshMobile()}', '${role(base)}');
     insert into public.staff_branches (tenant_id, staff_id, branch_id) values ('${company}', '${staff}', '${branch}');
     select public.auth_provision_password('${user}', '${testPassword()}');
     select public.auth_provision_staff_login('${staff}', '${user}', '${username}');`,
  );
}

const open = async (browser: Browser, baseURL: string, who: string, onPhone = false) =>
  (await contextAs(browser, baseURL, who, onPhone ? phone : desk)).newPage();

/** Reads the key that the page shows and types the app's code for this moment. */
async function setUpApp(page: Page, press: string): Promise<string> {
  const secret = (await page.locator(".tf-setup__key").innerText()).replace(/\s/g, "");
  await page.getByRole("textbox", { name: "6-digit code" }).fill(hotp(secret, stepAt(Date.now())));
  await page.getByRole("button", { name: press }).click();
  return secret;
}

async function chooseMandatory(page: Page, base: string, when: string): Promise<void> {
  await page.goto(`/staff/roles/${role(base)}`);
  await page.getByRole("combobox", { name: "Two-step sign-in" }).selectOption("mandatory");
  await page.getByRole("combobox", { name: "When it starts" }).selectOption({ label: when });
}

const saveRule = (page: Page) =>
  page
    .locator(".app-stack", { has: page.getByRole("combobox", { name: "Two-step sign-in" }) })
    .last()
    .getByRole("button", { name: "Save" })
    .click();

const banner = (page: Page) => page.getByRole("status").filter({ hasText: "two-step sign-in" });

async function noSideScroll(page: Page, picture: string): Promise<void> {
  const before = page.viewportSize()!;
  for (const width of [360, 768, 1280]) {
    await page.setViewportSize({ width, height: 860 });
    const over = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(over, `${picture} at ${width}`).toBeLessThanOrEqual(0);
    if (process.env.PICTURES_DIR) await page.waitForTimeout(400);
    if (process.env.PICTURES_DIR)
      await page.screenshot({ path: `${process.env.PICTURES_DIR}/${picture}-${width}.png` });
  }
  await page.setViewportSize(before);
}

test.beforeAll(async () => {
  const branch = randomUUID();
  sql(
    `select app.create_tenant('${company}', 'Grace Test Company', 'Grace Test Company');
     insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone)
     values ('${branch}', '${company}', 'Grace Branch', 'Grace Test', 'Branch', '1 Test Lane, Kochi', '682003', '4840000019');`,
  );
  await person(name.owner, "owner", branch);
  await person(name.manager, "branch_manager", branch);
  await person(name.field, "field_staff", branch);
});

test("a role becomes Mandatory: the banner first, then the second check on the open screen", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(240_000);
  const owner = await open(browser, baseURL!, name.owner);
  const manager = await open(browser, baseURL!, name.manager);
  const field = await open(browser, baseURL!, name.field, true);

  await test.step("the Super Admin sets up their own first", async () => {
    await chooseMandatory(owner, "branch_manager", "In 7 days");
    await noSideScroll(owner, "role-set-up-first");
    await owner.getByRole("link", { name: "Set it up in My profile" }).click();
    await owner.getByRole("button", { name: "Set up authenticator app" }).click();
    await setUpApp(owner, "Confirm");
    await expect(owner.getByText("Your authenticator app is set up.")).toBeVisible();
  });

  await test.step("in 7 days: nobody is stopped, and the person sees when it starts", async () => {
    await manager.goto("/");
    await expect(banner(manager)).toHaveCount(0);
    await chooseMandatory(owner, "branch_manager", "In 7 days");
    await saveRule(owner);
    await expect(owner.getByText(/It starts on /).first()).toBeVisible();
    await noSideScroll(owner, "role-in-grace");
    await manager.goto("/");
    await expect(banner(manager)).toBeVisible();
    await noSideScroll(manager, "banner-office");
    await manager.goto("/jobs");
    await expect(banner(manager)).toBeVisible();
    await expect(manager).toHaveURL(/\/jobs/);
    await field.goto("/field");
    await expect(banner(field)).toHaveCount(0);
  });

  await test.step("the period is over: the open screen asks, and the person goes on", async () => {
    sql(
      `update app_auth.role_two_factor set mandatory_from = now() - interval '1 minute' where tenant_id = '${company}';
       update app_auth.sessions set second_step_due_at = now() - interval '1 minute'
       where tenant_id = '${company}' and second_step_due_at is not null;`,
    );
    await manager.goto("/jobs");
    await expect(manager).toHaveURL(/\/sign-in\/code/);
    await expect(manager.getByText("Your organisation now asks for a second check.")).toBeVisible();
    await noSideScroll(manager, "owed-app");
    await setUpApp(manager, "Sign in");
    await expect(manager).not.toHaveURL(/sign-in/);
    await manager.goto("/jobs");
    await expect(manager).toHaveURL(/\/jobs/);
    await expect(banner(manager)).toHaveCount(0);
    // The Super Admin gave theirs when they set the app up, so nothing stops them.
    await owner.goto("/settings");
    await expect(owner).toHaveURL(/\/settings/);
  });

  await test.step("Now: the phone in the field is asked at its next page", async () => {
    await chooseMandatory(owner, "field_staff", "In 7 days");
    await saveRule(owner);
    await expect(owner.getByText(/It starts on /).first()).toBeVisible();
    await field.goto("/field");
    await expect(banner(field)).toBeVisible();
    await noSideScroll(field, "banner-field");
    await owner.getByRole("combobox", { name: "Two-step sign-in" }).selectOption("off");
    await saveRule(owner);
    await expect
      .poll(() =>
        sql(`select mode from app_auth.role_two_factor where role_id = '${role("field_staff")}'`),
      )
      .toBe("off");
    await field.goto("/field");
    await expect(banner(field)).toHaveCount(0);
    // Presses inside the app, so that the gatekeeper remembers a live session for a minute.
    await field.locator('a[href="/me"]').first().click();
    await expect(field).toHaveURL(/\/me$/);
    await chooseMandatory(owner, "field_staff", "Now");
    await saveRule(owner);
    await expect
      .poll(() =>
        sql(`select mode from app_auth.role_two_factor where role_id = '${role("field_staff")}'`),
      )
      .toBe("mandatory");
    await field.getByRole("link", { name: "My documents" }).click();
    await expect(field.locator(".tf-setup__key")).toBeVisible();
    await expect(field).toHaveURL(/\/sign-in\/code/);
    await setUpApp(field, "Sign in");
    await expect(field).toHaveURL(/\/field/);
  });
});
