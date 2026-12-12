import { expect, test } from "@playwright/test";
import { DEMO_TENANT, SEPT_TENANT, accessTokenOf, signIn } from "../e2e/people";
import { contextAs, sql } from "./helpers";

// Phase 1 acceptance (T12) spot checks. The full proofs are the database gates (every table, every
// role); these confirm the same rules hold through the running app, signed in for real.

const demoJob = "d1e00000-0000-4000-8000-000000000002";
const demoCustomer = "d1d00000-0000-4000-8000-000000000001";

test.describe("two-tenant separation", () => {
  test("the other company's job and customer pages are not found", async ({ browser, baseURL }) => {
    const ctx = await contextAs(browser, baseURL!, "sept.owner");
    const page = await ctx.newPage();
    for (const path of [
      `/jobs/${demoJob}`,
      `/jobs/${demoJob}/dispatch`,
      `/customers/${demoCustomer}`,
    ]) {
      await page.goto(path);
      await expect(page.getByText("Anita Varghese")).toHaveCount(0);
      await expect(page.getByText("PD-900002")).toHaveCount(0);
    }
    await ctx.close();
  });

  for (const [who, own, other] of [
    ["sept.owner", SEPT_TENANT, DEMO_TENANT],
    ["demo.owner", DEMO_TENANT, SEPT_TENANT],
  ] as const) {
    test(`${who} reads only their own company's rows through the data API`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, who);
      const token = await accessTokenOf(jar);
      const api = process.env.NEXT_PUBLIC_SUPABASE_URL!;
      const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!;
      const tables = [
        "jobs",
        "customers",
        "customer_addresses",
        "payments",
        "invoice_rows",
        "cash_handovers",
        "job_stage_history",
        "notifications",
        "staff_profiles",
        "workspaces",
        "activity_log",
        "location_points",
        "tracking_links",
        "incentive_lines",
        "message_log",
        "ratings",
      ];
      const leaks: string[] = [];
      for (const table of tables) {
        const res = await fetch(`${api}/rest/v1/${table}?select=tenant_id&limit=1000`, {
          headers: { apikey: key, authorization: `Bearer ${token}` },
        });
        if (!res.ok) continue; // a table this role may not read at all is separated too
        const rows = (await res.json()) as Array<{ tenant_id: string }>;
        if (rows.some((r) => r.tenant_id === other)) leaks.push(table);
        if (rows.some((r) => r.tenant_id !== own)) leaks.push(`${table} (unknown tenant)`);
      }
      // The other company does have rows in these tables, so an empty answer is a real test.
      for (const table of ["customers", "staff_profiles", "workspaces"]) {
        expect(
          Number(sql(`select count(*) from public.${table} where tenant_id = '${other}'`)),
          `${table} rows for the other company`,
        ).toBeGreaterThan(0);
      }
      expect(leaks).toEqual([]);
      await jar.dispose();
    });
  }
});

// Phase 1 section 4.6, spot checks: [person, page, may open it]. A refused page sends the person
// back to their home screen ("/") or, where the database decides per branch, opens with a plain
// "you cannot" message and no data; the server and database refuse the actions behind it too.
const REFUSAL = /^(Only the Super Admin|You cannot)/;
const matrix: Array<[string, string, boolean]> = [
  ["demo.field1", "/jobs", false],
  ["demo.field1", "/jobs/new", true],
  ["demo.field1", "/money/cash", false],
  ["demo.field1", "/settings/workspaces", false],
  ["demo.field1", "/earnings/rules", false],
  ["demo.field1", "/field", true],
  ["demo.reception", "/jobs", true],
  ["demo.reception", "/jobs/new", true],
  ["demo.reception", "/money/receive", true],
  ["demo.reception", "/money/cash", false],
  ["demo.reception", "/money/close", false],
  ["demo.reception", "/settings/workspaces", false],
  ["demo.reception", "/customers/import", false],
  ["demo.reception", "/earnings/rules", false],
  ["demo.cashier", "/money/cash", true],
  ["demo.cashier", "/money/close", true],
  ["demo.cashier", "/settings/workspaces", false],
  ["demo.cashier", "/customers/import", false],
  ["demo.verifier", "/jobs", true],
  ["demo.verifier", "/jobs/new", false],
  ["demo.verifier", "/money/receive", false],
  ["demo.manager", "/customers/import", true],
  ["demo.manager", "/money/close", true],
  ["demo.manager", "/settings/workspaces", false],
  ["demo.manager", "/earnings/rules", false],
  ["demo.owner", "/settings/workspaces", true],
  ["demo.owner", "/earnings/rules", true],
];

test("permission matrix spot checks (section 4.6)", async ({ browser, baseURL }) => {
  test.setTimeout(120_000);
  const wrong: string[] = [];
  const byPerson = new Map<string, Array<[string, boolean]>>();
  for (const [who, path, ok] of matrix)
    byPerson.set(who, [...(byPerson.get(who) ?? []), [path, ok]]);
  for (const [who, pages] of byPerson) {
    const ctx = await contextAs(browser, baseURL!, who);
    const page = await ctx.newPage();
    for (const [path, ok] of pages) {
      await page.goto(path);
      // A page that sends a person away now streams first and leaves with an in-page redirect
      // (DL-2830): wait for it to finish, so the check sees where the person ended up. Nothing
      // of the refused page is sent before the redirect; the test below still fails if they stay.
      await page.waitForLoadState("networkidle");
      if (await page.locator("#__next-page-redirect").count())
        await page.waitForURL((u) => u.pathname !== path, { timeout: 5_000 }).catch(() => {});
      const samePage = new URL(page.url()).pathname === path;
      const refusal = page.locator("main p").filter({ hasText: REFUSAL });
      const opened = samePage && (await refusal.count()) === 0;
      if (opened !== ok) wrong.push(`${who} ${ok ? "cannot open" : "can open"} ${path}`);
    }
    await ctx.close();
  }
  expect(wrong, wrong.join("\n")).toEqual([]);
});

test("a cashier is shown no Dispatch button (the server refusal is proven in the database gates)", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.cashier");
  const page = await ctx.newPage();
  await page.goto(`/jobs/${demoJob}/dispatch`);
  await expect(page.getByRole("button", { name: "Dispatch", exact: true })).toHaveCount(0);
  await ctx.close();
});
