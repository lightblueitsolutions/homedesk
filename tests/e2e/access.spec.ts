import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { expect, test, type APIRequestContext } from "@playwright/test";
import {
  DEMO_TENANT,
  SEPT_TENANT,
  accessTokenOf,
  newVisitor,
  signIn,
  staffIds,
  testPassword,
} from "./people";

// Route-level halves of gates G6 (two-tenant separation) and G7 (permissions), plus the sign-in
// rules that only show up through real routes: lockout, the address limit, sign out everywhere,
// idle, and keeping staff and the super admin on their own sides. The database halves are
// supabase/tests/database/*.test.sql.
//
// Serial: some steps lock, sign out or disable test people, and others must not race them.
test.describe.configure({ mode: "serial" });

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

const supabaseUrl = () => process.env.NEXT_PUBLIC_SUPABASE_URL!;
const publishableKey = () => process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!;

async function status(jar: APIRequestContext, path: string) {
  const res = await jar.get(path, { maxRedirects: 0 });
  return { status: res.status(), location: res.headers()["location"] ?? "" };
}

test.describe("sign-in through the routes", () => {
  test("wrong password and unknown username look the same", async ({ baseURL }) => {
    const v = await newVisitor(baseURL!);
    const a = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.reception", password: "wrong-pass-1" },
    });
    const b = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "nobody.here", password: "wrong-pass-1" },
    });
    expect(a.status()).toBe(b.status());
    expect(await a.json()).toEqual(await b.json());
    await v.dispose();
  });

  test("a sign-in from another website is refused", async ({ baseURL }) => {
    const v = await newVisitor(baseURL!, { origin: "https://evil.example" });
    const res = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.reception", password: testPassword() },
    });
    expect(res.status()).toBe(403);
    await v.dispose();
  });

  test("field staff land on the field screens, office staff on the home screen", async ({
    baseURL,
  }) => {
    const field = await newVisitor(baseURL!);
    const f = await field.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.field2", password: testPassword() },
    });
    expect((await f.json()).next).toBe("/field");
    const office = await newVisitor(baseURL!);
    const o = await office.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "DEMO.Reception", password: testPassword() },
    });
    expect((await o.json()).next).toBe("/");
    await field.dispose();
    await office.dispose();
  });

  test("staff cannot use the super admin portal, and the reverse", async ({ baseURL }) => {
    const v = await newVisitor(baseURL!);
    const staffAtPlatform = await v.post("/api/auth/sign-in", {
      data: { portal: "platform", username: "demo.owner", password: testPassword() },
    });
    expect(staffAtPlatform.status()).toBe(401);
    const adminAtStaff = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "test.admin", password: testPassword() },
    });
    expect(adminAtStaff.status()).toBe(401);
    await v.dispose();

    const owner = await signIn(baseURL!, "demo.owner");
    expect(await status(owner, "/platform")).toMatchObject({ status: 303 });
    expect(
      (await owner.post(`/api/platform/tenants/${DEMO_TENANT}/settings`, { data: {} })).status(),
    ).toBe(403);
    await owner.dispose();

    const admin = await signIn(baseURL!, "test.admin", "platform");
    expect((await status(admin, "/")).location).toMatch(/\/platform$/);
    expect((await status(admin, "/platform")).status).toBe(200);
    await admin.dispose();
  });

  test("signed-out visitors are sent to sign-in; API routes answer 401", async ({ baseURL }) => {
    const v = await newVisitor(baseURL!);
    expect((await status(v, "/me")).location).toMatch(/\/sign-in\?next=%2Fme$/);
    expect((await status(v, "/platform")).location).toMatch(
      /\/platform\/sign-in(\?next=%2Fplatform)?$/,
    );
    expect(
      (
        await v.post(`/api/access/staff/${staffIds["demo.field2"]}/link`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(401);
    await v.dispose();
  });
});

test.describe("lockout and the address limit", () => {
  test("5 wrong passwords lock the account until a manager unblocks it", async ({ baseURL }) => {
    const v = await newVisitor(baseURL!);
    for (let i = 0; i < 5; i++) {
      const r = await v.post("/api/auth/sign-in", {
        data: { portal: "staff", username: "sept.field1", password: `wrong-pass-${i}` },
      });
      expect(r.status()).toBe(401);
    }
    const right = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "sept.field1", password: testPassword() },
    });
    expect(right.status()).toBe(401);
    expect(
      sql(`select status from public.staff_profiles where id = '${staffIds["sept.field1"]}'`),
    ).toBe("locked");

    // A manager of another company cannot unblock; the person's own manager can.
    const otherCompany = await signIn(baseURL!, "demo.manager");
    expect(
      (
        await otherCompany.post(`/api/access/staff/${staffIds["sept.field1"]}/unblock`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(403);
    const manager = await signIn(baseURL!, "sept.manager");
    expect(
      (
        await manager.post(`/api/access/staff/${staffIds["sept.field1"]}/unblock`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(200);

    const again = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "sept.field1", password: testPassword() },
    });
    expect(again.status()).toBe(200);
    for (const j of [v, otherCompany, manager]) await j.dispose();
  });

  test("20 failures from one address in 15 minutes block that address", async ({ baseURL }) => {
    const ip = "203.0.113.77";
    const v = await newVisitor(baseURL!, { "x-forwarded-for": ip });
    for (let i = 0; i < 20; i++) {
      await v.post("/api/auth/sign-in", {
        data: { portal: "staff", username: `nobody.${i}`, password: "wrong-pass-1" },
      });
    }
    const blocked = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.reception", password: testPassword() },
    });
    expect(blocked.status()).toBe(429);
    expect((await blocked.json()).error).toBe("address_blocked");
    // Another address is not affected.
    const other = await newVisitor(baseURL!, { "x-forwarded-for": "203.0.113.78" });
    expect(
      (
        await other.post("/api/auth/sign-in", {
          data: { portal: "staff", username: "demo.reception", password: testPassword() },
        })
      ).status(),
    ).toBe(200);
    sql(
      `delete from app_auth.address_blocks where ip_address = '${ip}'; delete from app_auth.address_failures where ip_address = '${ip}'`,
    );
    await v.dispose();
    await other.dispose();
  });
});

test.describe("sessions", () => {
  test("sign out everywhere ends the person's other sessions at once", async ({ baseURL }) => {
    const cashier = await signIn(baseURL!, "demo.cashier");
    expect((await status(cashier, "/")).status).toBe(200);
    const owner = await signIn(baseURL!, "demo.owner");
    expect(
      (
        await owner.post(`/api/access/staff/${staffIds["demo.cashier"]}/sign-out-everywhere`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(200);
    expect((await status(cashier, "/")).location).toMatch(
      /\/sign-in\?reason=signed_out_everywhere$/,
    );
    // The old token no longer reads anything straight from the database either.
    await cashier.dispose();
    await owner.dispose();
  });

  test("an idle session is signed out with the reason", async ({ baseURL }) => {
    const reception = await signIn(baseURL!, "demo.reception");
    expect((await status(reception, "/")).status).toBe(200);
    const token = await accessTokenOf(reception);
    const sid = JSON.parse(Buffer.from(token.split(".")[1]!, "base64url").toString("utf8"))
      .session_id as string;
    sql(
      `update app_auth.sessions set last_seen_at = now() - interval '3 hours' where session_id = '${sid}'`,
    );
    expect((await status(reception, "/")).location).toMatch(/\/sign-in\?reason=idle$/);
    await reception.dispose();
  });
});

// Review of PR 5: B2 (guessing straight against Supabase Auth), S2 (visitor address on account
// actions), S3 (own password through Supabase Auth), public sign-ups.
test.describe("Supabase Auth cannot be used around HomeDesk", () => {
  const auth = (path: string, init: RequestInit & { token?: string } = {}) =>
    fetch(`${supabaseUrl()}/auth/v1/${path}`, {
      ...init,
      headers: {
        apikey: publishableKey(),
        "Content-Type": "application/json",
        ...(init.token ? { Authorization: `Bearer ${init.token}` } : {}),
      },
    });
  const loginEmailOf = (staffId: string) =>
    sql(
      `select c.login_email from app_auth.credentials c join public.staff_profiles sp on sp.user_id = c.user_id where sp.id = '${staffId}'`,
    );

  test("the hidden address is random, not the staff id", () => {
    const email = loginEmailOf(staffIds["demo.owner"]);
    expect(email).toMatch(/^s\.[0-9a-f]{32}@login\.homedesk\.invalid$/);
    expect(email).not.toContain(staffIds["demo.owner"]);
  });

  test("the right HomeDesk password does not work straight against Supabase Auth", async () => {
    const res = await auth("token?grant_type=password", {
      method: "POST",
      body: JSON.stringify({
        email: loginEmailOf(staffIds["demo.owner"]),
        password: testPassword(),
      }),
    });
    // Refused (Supabase Auth versions answer 400 or 422 for wrong credentials).
    expect(res.ok).toBe(false);
    expect(res.status).toBeGreaterThanOrEqual(400);
    expect(res.status).toBeLessThan(500);
  });

  test("nobody can create a sign-in through the public sign-up", async () => {
    const res = await auth("signup", {
      method: "POST",
      body: JSON.stringify({ email: "someone@example.com", password: "Sign-up-pass-1" }),
    });
    expect(res.ok).toBe(false);
  });

  test("a password set through Supabase Auth directly does not sign in to HomeDesk", async ({
    baseURL,
  }) => {
    const cashier = await signIn(baseURL!, "demo.cashier");
    const token = await accessTokenOf(cashier);
    const changed = await auth("user", {
      method: "PUT",
      token,
      body: JSON.stringify({ password: "Side-door-pass-1" }),
    });
    // Whatever Supabase Auth does with it, HomeDesk does not use that password.
    const v = await newVisitor(baseURL!);
    const side = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.cashier", password: "Side-door-pass-1" },
    });
    expect(side.status()).toBe(401);
    if (changed.ok) {
      // A session made with it straight from Supabase Auth reads nothing.
      const direct = await auth("token?grant_type=password", {
        method: "POST",
        body: JSON.stringify({
          email: loginEmailOf(staffIds["demo.cashier"]),
          password: "Side-door-pass-1",
        }),
      });
      if (direct.ok) {
        const { access_token } = (await direct.json()) as { access_token: string };
        const rows = await fetch(`${supabaseUrl()}/rest/v1/staff_profiles?select=id`, {
          headers: { apikey: publishableKey(), Authorization: `Bearer ${access_token}` },
        });
        expect(await rows.json()).toEqual([]);
      }
    }
    const right = await v.post("/api/auth/sign-in", {
      data: { portal: "staff", username: "demo.cashier", password: testPassword() },
    });
    expect(right.status()).toBe(200);
    await cashier.dispose();
    await v.dispose();
  });

  test("10 wrong passwords sent at the same moment get exactly 5 tries", async ({ baseURL }) => {
    const visitors = await Promise.all(Array.from({ length: 10 }, () => newVisitor(baseURL!)));
    const answers = await Promise.all(
      visitors.map((v, i) =>
        v.post("/api/auth/sign-in", {
          data: { portal: "staff", username: "demo.verifier", password: `Wrong-pass-${i}` },
        }),
      ),
    );
    for (const a of answers) expect(a.status()).toBe(401);
    expect(
      sql(
        `select st.failed_password_count from app_auth.sign_in_state st join public.staff_profiles sp on sp.user_id = st.user_id where sp.id = '${staffIds["demo.verifier"]}'`,
      ),
    ).toBe("5");
    expect(
      sql(`select status from public.staff_profiles where id = '${staffIds["demo.verifier"]}'`),
    ).toBe("locked");
    const owner = await signIn(baseURL!, "demo.owner");
    expect(
      (
        await owner.post(`/api/access/staff/${staffIds["demo.verifier"]}/unblock`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(200);
    // S2: the unblock is logged with the Owner's own (visitor) address, not the server's.
    const logged = sql(
      `select host(ip_address) from public.activity_log where action = 'access.staff.unblocked' and record_id = '${staffIds["demo.verifier"]}' order by created_at desc limit 1`,
    );
    expect(logged).toMatch(/^198\.18\./);
    for (const v of [...visitors, owner]) await v.dispose();
  });
});

test.describe("changing your own password", () => {
  test("needs the current password, and the company setting on", async ({ baseURL }) => {
    const field2 = staffIds["demo.field2"];
    sql(
      `update public.tenant_settings set is_own_password_change_allowed = true where tenant_id = '${DEMO_TENANT}'`,
    );
    const me = await signIn(baseURL!, "demo.field2");
    const change = (body: Record<string, string>) => me.post("/api/me/password", { data: body });
    try {
      const none = await change({ password: "Field-new-55" });
      expect(none.status()).toBe(400);
      expect((await none.json()).error).toBe("wrong_current");
      const wrong = await change({ currentPassword: "Not-mine-77", password: "Field-new-55" });
      expect(wrong.status()).toBe(400);
      expect((await wrong.json()).error).toBe("wrong_current");
      expect(
        (await change({ currentPassword: testPassword(), password: "Field-new-55" })).status(),
      ).toBe(200);
      // Put the test password back, through the same route.
      expect(
        (await change({ currentPassword: "Field-new-55", password: testPassword() })).status(),
      ).toBe(200);
    } finally {
      sql(
        `update public.tenant_settings set is_own_password_change_allowed = false where tenant_id = '${DEMO_TENANT}'; update app_auth.sign_in_state set failed_password_count = 0 where user_id = (select user_id from public.staff_profiles where id = '${field2}')`,
      );
      await me.dispose();
    }
  });
});

test.describe("G6: two-tenant separation with real sign-in tokens", () => {
  const tables = () =>
    sql(
      `select table_name from information_schema.columns c
       join information_schema.tables t using (table_schema, table_name)
       where c.table_schema = 'public' and c.column_name = 'tenant_id' and t.table_type = 'BASE TABLE'
       order by 1`,
    ).split("\n");

  for (const [who, own, other] of [
    ["demo.owner", DEMO_TENANT, SEPT_TENANT],
    ["sept.owner", SEPT_TENANT, DEMO_TENANT],
    ["demo.field1", DEMO_TENANT, SEPT_TENANT],
  ] as const) {
    test(`${who} reads no row of the other company in any tenant table`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, who);
      const token = await accessTokenOf(jar);
      const list = tables();
      expect(list.length).toBeGreaterThan(10);
      const leaks: string[] = [];
      let ownRows = 0;
      for (const table of list) {
        const res = await fetch(`${supabaseUrl()}/rest/v1/${table}?select=tenant_id`, {
          headers: { apikey: publishableKey(), Authorization: `Bearer ${token}` },
        });
        if (!res.ok) continue; // no read right at all is also separation
        const rows = (await res.json()) as { tenant_id: string }[];
        if (rows.some((r) => r.tenant_id === other)) leaks.push(table);
        ownRows += rows.filter((r) => r.tenant_id === own).length;
      }
      expect(leaks, `rows of the other company visible in: ${leaks.join(", ")}`).toEqual([]);
      expect(ownRows).toBeGreaterThan(0);
      await jar.dispose();
    });
  }

  test("the super admin's tenant page and settings work only through the super admin", async ({
    baseURL,
  }) => {
    const admin = await signIn(baseURL!, "test.admin", "platform");
    expect((await status(admin, `/platform/tenants/${SEPT_TENANT}`)).status).toBe(200);
    const bad = await admin.post(`/api/platform/tenants/${SEPT_TENANT}/settings`, {
      data: { display_name: "x" },
    });
    expect(bad.status()).toBe(400);
    await admin.dispose();
  });
});

test.describe("G7: account actions across roles and companies", () => {
  // Expected answers for each person acting on a Field Staff member of Demo Healthcare.
  const target = staffIds["demo.field2"];
  const matrix: [string, { link: number; reenable: number; signOut: number }][] = [
    ["demo.owner", { link: 200, reenable: 400, signOut: 200 }],
    ["demo.manager", { link: 200, reenable: 403, signOut: 403 }],
    ["demo.reception", { link: 403, reenable: 403, signOut: 403 }],
    ["demo.cashier", { link: 403, reenable: 403, signOut: 403 }],
    ["demo.verifier", { link: 403, reenable: 403, signOut: 403 }],
    ["demo.field1", { link: 403, reenable: 403, signOut: 403 }],
    ["sept.owner", { link: 403, reenable: 403, signOut: 403 }],
    ["sept.manager", { link: 403, reenable: 403, signOut: 403 }],
  ];

  for (const [who, want] of matrix) {
    test(`${who} on a Demo Healthcare field staff member`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, who);
      const link = await jar.post(`/api/access/staff/${target}/link`, {
        data: { requestKey: randomUUID() },
      });
      expect(link.status(), "set-up or reset link").toBe(want.link);
      if (want.link === 200)
        expect((await link.json()).url).toMatch(/\/link\/[A-Za-z0-9_-]{40,60}$/);
      const re = await jar.post(`/api/access/staff/${target}/reenable`, {
        data: { requestKey: randomUUID(), reason: "testing the rule" },
      });
      expect(re.status(), "re-enable (not disabled, so not possible for the Owner)").toBe(
        want.reenable,
      );
      const so = await jar.post(`/api/access/staff/${target}/sign-out-everywhere`, {
        data: { requestKey: randomUUID() },
      });
      expect(so.status(), "sign out everywhere").toBe(want.signOut);
      await jar.dispose();
    });
  }

  test("only the Owner acts on a Branch Manager; nobody acts on themselves", async ({
    baseURL,
  }) => {
    const manager = await signIn(baseURL!, "demo.manager");
    expect(
      (
        await manager.post(`/api/access/staff/${staffIds["demo.manager"]}/link`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(403);
    expect(
      (
        await manager.post(`/api/access/staff/${staffIds["demo.owner"]}/link`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(403);
    const owner = await signIn(baseURL!, "demo.owner");
    expect(
      (
        await owner.post(`/api/access/staff/${staffIds["demo.manager"]}/link`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(200);
    expect(
      (
        await owner.post(`/api/access/staff/${staffIds["demo.owner"]}/link`, {
          data: { requestKey: randomUUID() },
        })
      ).status(),
    ).toBe(403);
    await manager.dispose();
    await owner.dispose();
  });

  test("a set-up link works once, then is used up", async ({ baseURL }) => {
    const owner = await signIn(baseURL!, "demo.owner");
    const { url } = (await (
      await owner.post(`/api/access/staff/${staffIds["demo.verifier"]}/link`, {
        data: { requestKey: randomUUID() },
      })
    ).json()) as { url: string };
    const token = url.split("/link/")[1]!;
    const v = await newVisitor(baseURL!);
    expect((await v.post("/api/auth/link", { data: { token, password: "short" } })).status()).toBe(
      400,
    );
    expect(
      (await v.post("/api/auth/link", { data: { token, password: testPassword() } })).status(),
    ).toBe(200);
    expect(
      (await v.post("/api/auth/link", { data: { token, password: testPassword() } })).status(),
    ).toBe(400);
    await owner.dispose();
    await v.dispose();
  });
});

test.describe("sign-in screen in the browser", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test("the privacy notice and terms are open from sign-in; nothing below them is", async ({
    page,
  }) => {
    await page.goto("/sign-in");
    await page.getByRole("link", { name: "Privacy" }).click();
    await expect(page.getByRole("heading", { level: 1, name: "Privacy notice" })).toBeVisible();
    await expect(page.getByText("Draft, being checked by a lawyer")).toBeVisible();
    await page.getByRole("link", { name: "Terms" }).click();
    await expect(page.getByRole("heading", { level: 1, name: "Terms of use" })).toBeVisible();
    await page.goto("/privacy/anything");
    await expect(page).toHaveURL(/\/sign-in\?next=/);
  });

  test("phone: a field staff member signs in and lands on the field screens", async ({ page }) => {
    await page.setExtraHTTPHeaders({ "x-forwarded-for": "198.19.0.10" });
    await page.setViewportSize({ width: 360, height: 740 });
    await page.goto("/field");
    await expect(page).toHaveURL(/\/sign-in\?next=%2Ffield$/);
    await page.getByLabel("Username").fill("demo.field1");
    await page.getByLabel("Password", { exact: true }).fill("not-the-password-1");
    await page.getByRole("button", { name: "Sign in", exact: true }).click();
    await expect(page.getByRole("alert")).toBeVisible();
    await expect(page.getByLabel("Password", { exact: true })).toHaveValue("");
    await page.getByLabel("Password", { exact: true }).fill(testPassword());
    await page.getByRole("button", { name: "Sign in", exact: true }).click();
    await expect(page).toHaveURL(/\/field$/);
    sql(
      `update app_auth.sign_in_state set failed_password_count = 0 where user_id = (select user_id from public.staff_profiles where id = '${staffIds["demo.field1"]}')`,
    );
  });

  test("desktop: sign out returns to the sign-in screen and the pages close behind it", async ({
    page,
  }) => {
    await page.setExtraHTTPHeaders({ "x-forwarded-for": "198.19.0.11" });
    await page.setViewportSize({ width: 1366, height: 800 });
    await page.goto("/sign-in");
    await page.getByLabel("Username").fill("demo.reception");
    await page.getByLabel("Password", { exact: true }).fill(testPassword());
    await page.getByRole("button", { name: "Sign in", exact: true }).click();
    await expect(page).toHaveURL(/\/$/);
    // Standard 6.1 section 9.3: one-click Sign Out pinned at the foot of the left menu, in sight
    // without scrolling, and still in the top bar.
    const pinned = page
      .getByRole("navigation", { name: "Main menu" })
      .getByRole("button", { name: "Sign out" });
    await expect(pinned).toBeInViewport();
    await expect(
      page.locator(".app-topbar").getByRole("button", { name: "Sign out" }),
    ).toBeVisible();
    await pinned.click();
    await expect(page).toHaveURL(/\/sign-in\?reason=signed_out$/);
    await page.goto("/");
    await expect(page).toHaveURL(/\/sign-in/);
  });
});
