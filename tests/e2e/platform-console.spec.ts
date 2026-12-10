import { randomUUID } from "node:crypto";
import { expect, test, type APIRequestContext } from "@playwright/test";
import { DEMO_TENANT, newVisitor, signIn, staffIds } from "./people";

// Phase 4 steps 1 and 2 (TC-P4M1-05 to 08), through the real routes: Support sees the console but
// can change and download nothing; tenant users (Owners included) never reach it; the Super admin
// manages platform users and the account actions on a tenant's staff.
test.describe.configure({ mode: "serial" });

async function status(jar: APIRequestContext, path: string) {
  const res = await jar.get(path, { maxRedirects: 0 });
  return { status: res.status(), location: res.headers()["location"] ?? "" };
}

test("Support sees tenants, plans and a tenant page, read only", async ({ baseURL }) => {
  const support = await signIn(baseURL!, "test.support", "platform");
  expect((await status(support, "/platform")).status).toBe(200);
  expect((await status(support, "/platform/plans")).status).toBe(200);
  const page = await support.get(`/platform/tenants/${DEMO_TENANT}`);
  expect(page.status()).toBe(200);
  const html = await page.text();
  expect(html).toContain("signed in as Support");
  expect(html).not.toContain("Save settings");
  // Super admin only pages send Support back to the tenant list.
  expect((await status(support, "/platform/users")).location).toMatch(/\/platform$/);
  expect((await status(support, "/platform/sms")).location).toMatch(/\/platform$/);
  await support.dispose();
});

test("Support cannot change anything through any route", async ({ baseURL }) => {
  const support = await signIn(baseURL!, "test.support", "platform");
  const settings = await support.post(`/api/platform/tenants/${DEMO_TENANT}/settings`, {
    data: {
      display_name: "Changed by Support",
      legal_name: "Changed by Support",
      currency_code: "INR",
      time_zone: "Asia/Kolkata",
      phone_country_code: "+91",
      sign_in_method: "password",
      idle_sign_out_minutes: 30,
      is_own_password_change_allowed: false,
    },
  });
  expect(settings.status()).toBe(403);
  const add = await support.post("/api/platform/users/add", {
    data: {
      full_name: "Sneaky",
      username: "sneaky.one",
      email: "s@example.invalid",
      role: "super_admin",
    },
  });
  expect(add.status()).toBe(403);
  const disable = await support.post(`/api/access/staff/${staffIds["demo.field2"]}/disable`, {
    data: { requestKey: randomUUID(), reason: "Support try" },
  });
  expect(disable.status()).toBe(403);
  await support.dispose();
});

test("an Owner never reaches the console or its routes", async ({ baseURL }) => {
  const owner = await signIn(baseURL!, "demo.owner");
  for (const p of ["/platform", "/platform/plans", "/platform/users"])
    expect((await status(owner, p)).status).toBe(303);
  const add = await owner.post("/api/platform/users/add", {
    data: {
      full_name: "Owner Try",
      username: "owner.try",
      email: "o@example.invalid",
      role: "support",
    },
  });
  expect(add.status()).toBe(403);
  await owner.dispose();
});

test("the Super admin adds a Support user whose one-time link works once", async ({ baseURL }) => {
  const admin = await signIn(baseURL!, "test.admin", "platform");
  expect((await status(admin, "/platform/users")).status).toBe(200);
  const username = `e2e.sup${Date.now().toString(36)}`.slice(0, 30);
  const add = await admin.post("/api/platform/users/add", {
    data: {
      full_name: "E2E Support",
      username,
      email: `${username}@example.invalid`,
      role: "support",
    },
  });
  expect(add.status()).toBe(200);
  const { link } = (await add.json()) as { link: string };
  const token = new URL(link).pathname.split("/").pop()!;
  const again = await admin.post("/api/platform/users/add", {
    data: {
      full_name: "E2E Support",
      username,
      email: `${username}@example.invalid`,
      role: "support",
    },
  });
  expect(await again.json()).toEqual({ error: "username_taken" });
  await admin.dispose();

  const page = await newVisitor(baseURL!);
  const shown = await page.get(`/link/${token}`);
  expect(shown.status()).toBe(200);
  expect(await shown.text()).toContain(username);
  const used = await page.post("/api/auth/link", {
    data: { token, password: "Support2026x" },
  });
  expect(used.status()).toBe(200);
  const twice = await page.post("/api/auth/link", {
    data: { token, password: "Support2026y" },
  });
  expect(twice.status()).toBe(400);
  await page.dispose();
});

test("the Super admin's account actions on a tenant's staff reach the route", async ({
  baseURL,
}) => {
  const admin = await signIn(baseURL!, "test.admin", "platform");
  const res = await admin.post(`/api/access/staff/${staffIds["demo.field2"]}/link`, {
    data: { requestKey: randomUUID() },
  });
  expect(res.status()).toBe(200);
  await admin.dispose();
});

// Phase 4 steps 3, 6, 7 and 8 (TC-P4M2-08): only the Super admin reaches the subscription door.
test("only the Super admin changes a company's subscription", async ({ baseURL }) => {
  const body = { data: { tenant_id: DEMO_TENANT, values: { status: "read_only", reason: "Try" } } };
  const support = await signIn(baseURL!, "test.support", "platform");
  expect((await support.post("/api/platform/subscription/set_state", body)).status()).toBe(403);
  const page = await (await support.get(`/platform/tenants/${DEMO_TENANT}`)).text();
  expect(page).not.toContain("Change this company");
  await support.dispose();

  const owner = await signIn(baseURL!, "demo.owner");
  expect((await owner.post("/api/platform/subscription/set_state", body)).status()).toBe(403);
  await owner.dispose();

  const admin = await signIn(baseURL!, "test.admin", "platform");
  expect((await admin.post("/api/platform/subscription/not_an_action", body)).status()).toBe(404);
  const html = await (await admin.get(`/platform/tenants/${DEMO_TENANT}`)).text();
  expect(html).toContain("Change this company");
  const same = await admin.post("/api/platform/subscription/set_branches", {
    data: { tenant_id: DEMO_TENANT, values: { allowed_branches: 1000 } },
  });
  expect(same.status()).toBe(200);
  const noReason = await admin.post("/api/platform/subscription/set_state", {
    data: { tenant_id: DEMO_TENANT, values: { status: "read_only" } },
  });
  expect(noReason.status()).toBe(400);
  expect((await noReason.json()).error).toBe("reason_needed");
  await admin.dispose();
});

// Phase 4 step 4 (TC-P4M3-01): the hidden onboarding page and its route are the Super admin's only.
test("only the Super admin reaches the hidden onboarding page", async ({ baseURL }) => {
  const support = await signIn(baseURL!, "test.support", "platform");
  expect((await status(support, "/platform/onboard")).location).toMatch(/\/platform$/);
  expect((await support.post("/api/platform/onboard", { data: { values: {} } })).status()).toBe(
    403,
  );
  const list = await (await support.get("/platform")).text();
  expect(list).not.toContain("/platform/onboard");
  await support.dispose();

  const owner = await signIn(baseURL!, "demo.owner");
  expect((await owner.post("/api/platform/onboard", { data: { values: {} } })).status()).toBe(403);
  await owner.dispose();

  const admin = await signIn(baseURL!, "test.admin", "platform");
  expect((await status(admin, "/platform/onboard")).status).toBe(200);
  const bad = await admin.post("/api/platform/onboard", { data: { values: { legal_name: "X" } } });
  expect(bad.status()).toBe(400);
  await admin.dispose();
});
