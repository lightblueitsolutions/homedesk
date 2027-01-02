import { randomUUID } from "node:crypto";
import { globSync } from "node:fs";
import { expect, test, type APIRequestContext } from "@playwright/test";
import { DEMO_TENANT, SEPT_TENANT, signIn } from "../e2e/people";
import { W, contextAs, firstEntry, freshMobile, sql } from "./helpers";

// The separation of two companies on every page, download, link and address of the site (M13). The
// database half is supabase/tests/database/99_m13_company_walk.test.sql. The pages and addresses
// come from the folders of src/app: a new one that is not named here makes this test fail.

const companies = [
  { who: "demo.owner", own: DEMO_TENANT, other: SEPT_TENANT },
  { who: "sept.owner", own: SEPT_TENANT, other: DEMO_TENANT },
] as const;

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g;

/** Everything that belongs to one company only: the ids of its records, and names, numbers and order numbers. */
const belongings = (() => {
  const cache = new Map<string, { ids: Map<string, string>; words: string[] }>();
  return (tenant: string) => {
    const known = cache.get(tenant);
    if (known) return known;
    const tables = sql(
      `select string_agg(c.relname, ',') from pg_class c
       join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id'
       join pg_attribute i on i.attrelid = c.oid and i.attname = 'id' and i.atttypid = 'uuid'::regtype
       where c.relkind = 'r' and c.relnamespace = 'public'::regnamespace`,
    ).split(",");
    const ids = new Map(
      sql(
        tables
          .map((t) => `select id || '|${t}' from public.${t} where tenant_id = '${tenant}'`)
          .join(" union all "),
      )
        .split("\n")
        .map((line) => line.split("|") as [string, string]),
    );
    const words = sql(
      `with w(t, v) as (
         select tenant_id, job_number from public.jobs
         union select tenant_id, right(mobile, 10) from public.customers where mobile is not null
         union select tenant_id, right(mobile, 10) from public.staff_profiles where mobile is not null
         union select tenant_id, name from public.customers where name ~ ' ' and length(name) > 7
         union select tenant_id, full_name from public.staff_profiles where full_name ~ ' ' and length(full_name) > 7
         union select tenant_id, name from public.branches where length(name) > 7
         union select tenant_id, trade_name from public.branches where length(trade_name) > 7)
       select v from w group by v having count(distinct t) = 1 and min(t::text) = '${tenant}'`,
    ).split("\n");
    const found = { ids, words };
    cache.set(tenant, found);
    return found;
  };
})();

/** What of the other company an answer holds, apart from what was sent. */
function othersIn(text: string, other: string, sent: string[] = []): string[] {
  const { ids, words } = belongings(other);
  const out = new Set<string>();
  for (const id of text.match(UUID) ?? [])
    if (ids.has(id) && !sent.includes(id)) out.add(`${ids.get(id)} ${id}`);
  for (const word of words) if (text.includes(word) && !sent.includes(word)) out.add(word);
  return [...out];
}

const one = (query: string) => sql(query).split("\n")[0] ?? "";
const first =
  (table: string, where = "true") =>
  (tenant: string) =>
    one(
      `select id from public.${table} where tenant_id = '${tenant}' and ${where} order by created_at, id limit 1`,
    );

const order = first(
  "jobs",
  "not is_pending_lead and completed_at is null and cancelled_at is null",
);
const item = first("follow_up_items", "status = 'open'");
/** The pages about one record: which record goes in the address. */
const records: Record<string, (tenant: string) => string> = {
  "/announcements/[id]": first("announcements"),
  "/branches/[id]": first("branches"),
  "/complaints/[id]": first("complaints"),
  "/customers/[id]": first("customers", "status = 'active'"),
  "/field/jobs/[id]": order,
  "/follow-ups/[id]": item,
  "/follow-ups/[id]/convert": item,
  "/jobs/[id]": order,
  "/jobs/[id]/dispatch": order,
  "/jobs/[id]/slip": order,
  "/jobs/trip/[id]": first("trips"),
  "/leads/[id]": first("leads"),
  "/leads/[id]/convert": first("leads"),
  "/money/matching/[id]": first("reconciliation_uploads"),
  "/recurring/[id]": first("recurring_plans"),
  "/recurring/[id]/edit": first("recurring_plans"),
  "/recurring/calls/[id]": first("follow_up_items", "recurring_plan_id is not null"),
  "/reports/own/[id]": first("saved_reports"),
  "/reports/own/[id]/edit": first("saved_reports"),
  "/settings/workspaces/[id]": first("workspaces"),
  "/staff/[id]": first("staff_profiles"),
  "/staff/[id]/activity": first("staff_profiles"),
  "/staff/roles/[id]": first("roles", "not is_built_in"),
  "/platform/tenants/[tenantId]": (tenant) => tenant,
};
/** Pages of the site whose address holds something else than a record. */
const keyed: Record<string, string[]> = {
  "/reports/[key]": sql(
    `select string_agg(report_key, ',') from app.reports where not is_base`,
  ).split(","),
};
/** Pages for visitors with a link: walked with real links in the tests below. */
const linked = ["/link/[token]", "/b/[code]", "/l/[code]", "/r/[code]", "/t/[code]", "/w/[code]"];

const addresses = globSync("src/app/**/page.tsx")
  .map(
    (f) =>
      f
        .replace(/^src\/app/, "")
        .replace(/\/page\.tsx$/, "")
        .replace(/\/\([^)]*\)/g, "") || "/",
  )
  .sort();

/** One record of every kind that has a page, in both companies; the seed has them for neither. */
const TAG = "M13 walk";
const code = (kind: string, tenant: string) => `${kind}${tenant.slice(0, 2)}`.padEnd(43, "M13");
const remove = () =>
  sql(`set session_replication_role = replica;
    update public.jobs set trip_id = null where trip_id = md5('trips' || tenant_id)::uuid;
    ${[
      "tracking_links",
      "rating_links",
      "location_requests",
      "booking_links",
      "wallet_share_links",
      "trips",
      "announcements",
      "complaints",
      "follow_up_items",
      "leads",
      "reconciliation_uploads",
      "recurring_plans",
      "saved_reports",
      "roles",
    ]
      .map((t) => `delete from public.${t} where id = md5('${t}' || tenant_id)::uuid;`)
      .join("\n")}`);

test.beforeAll(async ({ browser, baseURL }) => {
  remove();
  // The second company starts without an open order: its own person makes one.
  if (!order(SEPT_TENANT)) {
    const ctx = await contextAs(browser, baseURL!, "sept.owner", {
      viewport: { width: 1280, height: 900 },
    });
    await firstEntry(await ctx.newPage(), W.septDeliveries, {
      mobile: freshMobile(),
      name: "Second Company",
      needs: "One box",
    });
    await ctx.close();
  }
  for (const { own: t } of companies)
    sql(`do $$
declare
  o public.staff_profiles; j public.jobs; v_cat uuid;
  k constant text := '${t}';
begin
  set local session_replication_role = replica;
  select s.* into o from public.staff_profiles s join public.roles r on r.id = s.role_id where s.tenant_id = k::uuid and r.base_key = 'owner' order by s.created_at limit 1;
  select x.* into j from public.jobs x where x.tenant_id = k::uuid and x.address_id is not null and not x.is_pending_lead and x.completed_at is null and x.cancelled_at is null order by x.created_at, x.id limit 1;
  select id into v_cat from public.choice_lists where tenant_id = k::uuid and list_key = 'complaint_category' limit 1;
  insert into public.roles (id, tenant_id, name) values (md5('roles' || k)::uuid, k::uuid, '${TAG} role');
  insert into public.trips (id, tenant_id, branch_id) values (md5('trips' || k)::uuid, k::uuid, j.branch_id);
  update public.jobs set trip_id = md5('trips' || k)::uuid where id = j.id;
  insert into public.announcements (id, tenant_id, title, message, show_from, show_until, created_by)
    values (md5('announcements' || k)::uuid, k::uuid, '${TAG}', 'Hello', now() - interval '1 hour', now() + interval '7 days', o.id);
  insert into public.complaints (id, tenant_id, branch_id, complaint_number, customer_id, job_id, category_id, description, assigned_staff_id, created_by)
    values (md5('complaints' || k)::uuid, k::uuid, j.branch_id, 'CP-M13', j.customer_id, j.id, v_cat, '${TAG}', o.id, o.id);
  insert into public.leads (id, tenant_id, branch_id, owner_staff_id, mobile, name, source, next_call_at, created_by)
    values (md5('leads' || k)::uuid, k::uuid, j.branch_id, o.id, '+919700000013', '${TAG}', 'other', now(), o.id);
  insert into public.recurring_plans (id, tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id, repeat_every, repeat_unit, day_of_month, began_on, first_on, ends_on, needs_text, signed_by_staff_id, created_by)
    values (md5('recurring_plans' || k)::uuid, k::uuid, j.branch_id, j.workspace_id, j.customer_id, 'standing_order', j.address_id, 1, 'month', 5, current_date, current_date + 5, current_date + 95, '${TAG}', o.id, o.id);
  insert into public.follow_up_items (id, tenant_id, branch_id, kind, customer_id, workspace_id, recurring_plan_id, due_at, dedupe_key, created_by)
    values (md5('follow_up_items' || k)::uuid, k::uuid, j.branch_id, 'recurring_confirm', j.customer_id, j.workspace_id, md5('recurring_plans' || k)::uuid, now(), 'm13-' || k, o.id);
  insert into public.saved_reports (id, tenant_id, owner_staff_id, name, base, columns, created_by)
    values (md5('saved_reports' || k)::uuid, k::uuid, o.id, '${TAG}', 'incentive_lines', '["rule", "amount"]', o.id);
  insert into public.reconciliation_uploads (id, tenant_id, branch_id, file_name, column_map, compared_from, compared_to, row_count, matched_count, request_key, created_by)
    values (md5('reconciliation_uploads' || k)::uuid, k::uuid, j.branch_id, 'm13.csv', '{"invoice_number": "A", "amount": "B"}', current_date - 30, current_date, 1, 1, gen_random_uuid(), o.id);
  insert into public.tracking_links (id, tenant_id, job_id, branch_id, token_hash, expires_at)
    values (md5('tracking_links' || k)::uuid, k::uuid, j.id, j.branch_id, extensions.digest('${code("t", t)}', 'sha256'), now() + interval '1 day');
  insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at)
    values (md5('rating_links' || k)::uuid, k::uuid, j.id, j.branch_id, extensions.digest('${code("r", t)}', 'sha256'), now() + interval '1 day');
  insert into public.location_requests (id, tenant_id, branch_id, token_hash, channel, expires_at, max_uses)
    values (md5('location_requests' || k)::uuid, k::uuid, j.branch_id, extensions.digest('${code("l", t)}', 'sha256'), 'copy', now() + interval '1 day', 3);
  insert into public.booking_links (id, tenant_id, branch_id, is_on, workspace_ids, booking_ahead_days, daily_limit_per_mobile, link_code_hash)
    values (md5('booking_links' || k)::uuid, k::uuid, j.branch_id, true, array[j.workspace_id], 7, 3, extensions.digest('${code("b", t)}', 'sha256')) on conflict (tenant_id, branch_id) do nothing;
  insert into public.wallet_share_links (id, tenant_id, customer_id, token_hash, expires_at, request_key, created_by)
    values (md5('wallet_share_links' || k)::uuid, k::uuid, j.customer_id, app.auth_hash_token('${code("w", t)}'), now() + interval '1 day', gen_random_uuid(), o.id);
end $$;`);
});
test.afterAll(remove);

const read = async (jar: APIRequestContext, path: string) => {
  const res = await jar.get(path, { timeout: 60_000 });
  return { status: res.status(), text: await res.text(), url: new URL(res.url()).pathname };
};

test("every page of the site is in this walk", () => {
  const unknown = addresses.filter(
    (a) => a.includes("[") && !(a in records) && !(a in keyed) && !linked.includes(a),
  );
  expect(unknown).toEqual([]);
  expect(Object.keys(records).filter((a) => !addresses.includes(a))).toEqual([]);
  for (const { own } of companies) expect(belongings(own).words.length).toBeGreaterThan(5);
});

for (const { who, own, other } of companies) {
  test(`${who}: no page shows anything of the other company`, async ({ baseURL }) => {
    test.setTimeout(600_000);
    const jar = await signIn(baseURL!, who);
    const leaks: string[] = [];
    let shownOwn = 0;
    const plain = addresses.filter((a) => !a.includes("["));
    const reports = keyed["/reports/[key]"]!.map((k) => `/reports/${k}`);
    for (const path of [...plain, ...reports]) {
      const page = await read(jar, path);
      expect(page.status, path).toBeLessThan(500);
      if (othersIn(page.text, own).length) shownOwn += 1;
      const found = othersIn(page.text, other);
      if (found.length) leaks.push(`${path}: ${found.slice(0, 5).join(", ")}`);
    }
    expect(leaks, leaks.join("\n")).toEqual([]);
    // The same search finds the own company's names on most of these pages, so it can find.
    expect(shownOwn).toBeGreaterThan(80);
    await jar.dispose();
  });

  test(`${who}: the other company's records do not open`, async ({ baseURL }) => {
    test.setTimeout(600_000);
    const jar = await signIn(baseURL!, who);
    const leaks: string[] = [];
    const notOpen: string[] = [];
    const missing: string[] = [];
    for (const [address, pick] of Object.entries(records)) {
      const [mine, theirs] = [pick(own), pick(other)];
      if (!mine || !theirs) {
        missing.push(address);
        continue;
      }
      const place = (id: string) => address.replace(/\[[^\]]+\]/, id);
      if (!address.startsWith("/platform/")) {
        const page = await read(jar, place(mine));
        if (page.status !== 200 || !othersIn(page.text, own, [mine]).length) notOpen.push(address);
      }
      const page = await read(jar, place(theirs));
      expect(page.status, place(theirs)).toBeLessThan(500);
      const found = othersIn(page.text, other, [theirs]);
      if (found.length) leaks.push(`${address}: ${found.slice(0, 5).join(", ")}`);
    }
    expect(leaks, leaks.join("\n")).toEqual([]);
    expect(notOpen, "own records that do not open, so nothing is said about these pages").toEqual(
      [],
    );
    expect(missing, "no record in one of the companies").toEqual([]);
    await jar.dispose();
  });
}

/** Every record of one company, table by table, as one fingerprint each. */
function fingerprints(tenant: string): Record<string, string> {
  const tables = sql(
    `select string_agg(c.relname, ',') from pg_class c
     join pg_attribute a on a.attrelid = c.oid and a.attname = 'tenant_id' and not a.attisdropped
     where c.relkind in ('r', 'p') and not c.relispartition and c.relnamespace = 'public'::regnamespace`,
  ).split(",");
  return Object.fromEntries(
    sql(
      tables
        .map(
          (t) =>
            `select '${t}|' || count(*) || ':' || coalesce(md5(string_agg(x::text, '' order by x::text)), '') from public.${t} x where tenant_id = '${tenant}'`,
        )
        .join(" union all "),
    )
      .split("\n")
      .map((line) => line.split("|") as [string, string]),
  );
}

/**
 * Waits for the quiet part of a minute. The system's own timed jobs start on the full minute and write
 * alerts and reminders for every company; a comparison of all records across it finds those.
 */
async function quietMinute(): Promise<void> {
  await expect
    .poll(
      () => {
        const second = Number(sql("select floor(extract(second from clock_timestamp()))"));
        return second >= 10 && second <= 40;
      },
      { timeout: 60_000, intervals: [1_000] },
    )
    .toBe(true);
}

type Call = { path: string; get?: true; body?: Record<string, unknown>; sent?: string[] };
const NOBODY = "00000000-0000-4000-8000-0000000000ff";
/** Addresses that answer anyone the same and hold nothing of a company. */
const sameForAll = [
  "/.well-known/oauth-authorization-server/[[...path]]",
  "/.well-known/oauth-protected-resource/[[...path]]",
  "/api/health",
  "/api/mcp",
  "/api/version",
];
/** Addresses for others than a company's people, with tests of their own: the server that sends the
 * sign-in emails (its signature is checked) and the console of the product's own team. */
const others = ["/api/auth/send-email", "/product-console/[[...path]]"];
/** Addresses about the person who asks only: they take no record, so there is none to swap. */
const aboutMe = [
  "/api/auth/code-only/start",
  "/api/auth/code-only/verify",
  "/api/auth/code",
  "/api/auth/code/resend",
  "/api/auth/heartbeat",
  "/api/auth/link",
  "/api/auth/new-password",
  "/api/auth/sign-in",
  "/api/auth/sign-out",
  "/api/auth/two-factor/app",
  "/api/auth/two-factor/backup",
  "/api/auth/two-factor/setup",
  "/api/auth/two-factor/use-app",
  "/api/auth/two-factor/use-email",
  "/api/me/password",
  // The assistant's own door has its own separation test (tests/acceptance/ai-connector.spec.ts
  // and 99_m13_company_walk.test.sql for the functions behind it).
  "/connect-ai",
  // Leads the person who asks to the first Settings screen their role allows, or home.
  "/settings/start",
];
/** Only the timer may ask for these. */
const timer = [
  "/api/cron/backup",
  "/api/cron/file-removals",
  "/api/cron/job-health",
  "/api/cron/push",
];
/** Visitors' links: the test below, and 99_m13_visitor_walk.test.sql for what they change. */
const visitors = [
  "/api/b/[code]/[action]",
  "/api/b/[code]/photo",
  "/api/l/[code]",
  "/api/rate/[code]",
  "/api/track/[code]",
  "/api/track/[code]/photo",
];

/** What a signed-in person of one company asks with the records of the other. */
function calls(own: string, other: string): Record<string, Call[]> {
  const staff = first("staff_profiles", "username is not null")(other);
  const customer = first("customers", "status = 'active'")(other);
  const mine = first("customers", "status = 'active'")(own);
  const job = order(other);
  const branch = first("branches")(other);
  const address = first("customer_addresses")(other);
  const flag = first("flag_types")(other);
  const request = first("location_requests")(other);
  const workspace = first("workspaces")(other);
  const mobile = one(`select mobile from public.customers where id = '${customer}'`);
  const reason = "M13 walk of the other company";
  const now = new Date().toISOString();
  const post = (path: string, bodies: Record<string, unknown>[], sent: string[] = []): Call[] =>
    bodies.map((body) => ({ path, body: { requestKey: randomUUID(), ...body }, sent }));
  const name = { name: "M13 walk" };
  const label = { label: "M13 walk" };
  /** The settings tables with a change that each of them takes. */
  const patches: Record<string, Record<string, unknown>> = {
    workspaces: { display_name: "M13 walk" },
    workspace_stages: name,
    workspace_custom_fields: label,
    quick_entry_buttons: label,
    transport_options: name,
    message_templates: name,
    workspace_upload_rules: { instruction: "M13 walk" },
    vehicles: name,
    external_drivers: name,
  };
  const lists = Object.fromEntries(Object.keys(patches).map((t) => [t, first(t)(other)]));
  return {
    "/activity/download": [
      { path: "/activity/download", get: true },
      { path: `/activity/download?record=${job}`, get: true, sent: [job] },
      { path: `/activity/download?staff=${staff}&branch=${branch}`, get: true, sent: [staff] },
    ],
    "/settings/ai-assistant/export": [
      { path: "/settings/ai-assistant/export", get: true },
      { path: `/settings/ai-assistant/export?user=${staff}`, get: true, sent: [staff] },
    ],
    "/api/access/owner-handover": post("/api/access/owner-handover", [
      { action: "start", kind: "grant", toStaffId: staff },
    ]),
    "/api/access/staff/[staffId]/[action]": [
      "unblock",
      "disable",
      "reenable",
      "sign-out-everywhere",
      "link",
      "suspend",
      "unsuspend",
      "force-password",
      "cancel-force-password",
    ].flatMap((action) => post(`/api/access/staff/${staff}/${action}`, [{ reason }], [staff])),
    "/api/access/username-check": post("/api/access/username-check", [
      { username: "m13.walk", staffId: staff },
    ]),
    "/api/customers": post(
      "/api/customers",
      [
        { op: "find", params: { query: mobile } },
        { op: "find", params: { branchId: branch } },
        { op: "find", params: { flagTypeId: flag } },
        { op: "listExtras", ids: [customer] },
        { op: "byMobile", mobile },
        { op: "get", id: customer },
        { op: "history", id: customer, limit: 100 },
        { op: "update", id: customer, patch: { name: "M13 walk" } },
        {
          op: "addAddress",
          customerId: customer,
          input: {
            address_line1: "M13 walk",
            city: "Kochi",
            state_code: "IN-KL",
            country_code: "IN",
            pin_code: "682001",
          },
        },
        { op: "updateAddress", id: address, patch: { address_line1: "M13 walk" } },
        { op: "deleteAddress", id: address, reason },
        { op: "addNote", customerId: customer, body: "M13 walk" },
        { op: "addFlag", customerId: customer, flagTypeId: flag },
        { op: "addFlag", customerId: mine, flagTypeId: flag },
        {
          op: "startPhoto",
          customerId: customer,
          file: { name: "a.jpg", type: "image/jpeg", size: 1000 },
        },
        { op: "changeMobile", id: customer, mobile: "9700000099", reason },
        { op: "mergePreview", keepId: mine, mergeId: customer },
        { op: "merge", keepId: mine, mergeId: customer, reason },
        { op: "merge", keepId: customer, mergeId: mine, reason },
        { op: "anonymise", id: customer, reason, confirm: "ANONYMISE" },
        { op: "openWork", customerId: customer },
        { op: "fileRemovals", customerId: customer },
        { op: "saveFlagType", input: { id: flag, name: "M13 walk" } },
      ],
      [mobile.slice(-10), customer, mine],
    ),
    "/api/export/company": [{ path: "/api/export/company", get: true }],
    "/api/field/[action]": [
      ...post("/api/field/dispatch", [{ jobId: job, staffId: staff }]),
      ...post("/api/field/start", [{ jobId: job }]),
      ...post("/api/field/complete", [{ jobId: job, proofNote: "M13 walk" }]),
      ...post("/api/field/tracking_link", [{ jobId: job }]),
      ...post("/api/field/add_driver", [
        { jobId: job, name: "M13 walk", phone: "9700000098", vehicleNumber: "KL 07 M 1313" },
      ]),
    ],
    "/api/locate/[action]": [
      ...post("/api/locate/status", [{ requestId: request }]),
      ...post("/api/locate/job", [{ jobId: job }]),
      ...post("/api/locate/new_link", [
        { jobId: job, channel: "copy" },
        { branchId: branch, channel: "copy" },
      ]),
      ...post("/api/locate/attach", [{ requestId: request, jobIds: [order(own)] }]),
      ...post("/api/locate/set_point", [
        { jobId: job, source: "pin", latitude: 9.9, longitude: 76.2 },
      ]),
      ...post("/api/locate/revoke", [{ requestId: request }]),
    ],
    "/api/matching/[id]/file": ["csv", "xlsx", "pdf"].flatMap((format) =>
      post(`/api/matching/${first("reconciliation_uploads")(other)}/file`, [{ format }]),
    ),
    "/api/me/words": [{ path: "/api/me/words", get: true }],
    "/api/notifications": [
      { path: "/api/notifications", get: true },
      ...post("/api/notifications", [{ ids: [first("notifications")(other) || NOBODY] }]),
    ],
    "/api/notifications/latest": [{ path: "/api/notifications/latest", get: true }],
    "/api/notifications/push": [{ path: "/api/notifications/push", get: true }],
    "/api/offline/pack": [{ path: "/api/offline/pack", get: true }],
    "/api/offline/sync": post("/api/offline/sync", [
      ...["start", "complete"].map((kind) => ({
        client_change_id: randomUUID(),
        owner_staff_id: first("staff_profiles")(own),
        kind,
        job_id: job,
        changed_offline_at: now,
        proof_note: "M13 walk",
      })),
      {
        client_change_id: randomUUID(),
        owner_staff_id: staff,
        kind: "note",
        job_id: job,
        changed_offline_at: now,
        note: "M13 walk",
        base_note: "",
      },
    ]),
    "/api/settings": post("/api/settings", [
      ...Object.keys(lists).map((table) => ({ op: "list", table })),
      { op: "list", table: "workspace_stages", filter: { workspace_id: workspace } },
      ...Object.entries(lists).map(([table, id]) => ({
        op: "update",
        table,
        id: id || NOBODY,
        patch: patches[table],
      })),
      { op: "reorder", workspaceId: workspace, stageIds: [lists.workspace_stages] },
    ]),
    "/api/staff-photo/[id]": [{ path: `/api/staff-photo/${staff}`, get: true }],
    "/api/platform/onboard": post("/api/platform/onboard", [{ values: { name: "M13 walk" } }]),
    "/api/platform/subscription/[action]": ["set_plan", "suspend", "change_state"].flatMap((a) =>
      post(`/api/platform/subscription/${a}`, [{ tenant_id: other, values: { reason } }]),
    ),
    "/api/platform/tenants/[tenantId]/settings": post(`/api/platform/tenants/${other}/settings`, [
      { display_name: "M13 walk", legal_name: "M13 walk" },
    ]),
    "/api/platform/two-factor-reset/[staffId]": post(`/api/platform/two-factor-reset/${staff}`, [
      { reason },
    ]),
    "/api/platform/users/[action]": post("/api/platform/users/add", [
      { full_name: "M13 walk", username: "m13.walk", email: "m13@example.com", role: "super" },
    ]),
  };
}

test("every address of the site outside its pages is in this walk", () => {
  const routes = globSync(["src/app/**/route.ts", "src/app/.well-known/**/route.ts"])
    .map((f) =>
      f
        .replace(/^src\/app/, "")
        .replace(/\/route\.ts$/, "")
        .replace(/\/\([^)]*\)/g, ""),
    )
    .sort();
  const named = [
    ...Object.keys(calls(DEMO_TENANT, SEPT_TENANT)),
    ...sameForAll,
    ...others,
    ...aboutMe,
    ...timer,
    ...visitors,
  ].sort();
  expect(named).toEqual(routes);
});

for (const { who, own, other } of companies) {
  test(`${who}: a direct request with the other company's records gets and changes nothing`, async ({
    baseURL,
  }) => {
    test.setTimeout(600_000);
    const jar = await signIn(baseURL!, who);
    const wrong: string[] = [];
    let good = 0;
    const all = calls(own, other);
    // The company's own log and its one-time keys keep what these requests asked for, so its two
    // downloads hold the ids that were sent, and only those.
    const everSent = JSON.stringify(all).match(UUID) ?? [];
    await quietMinute();
    const before = fingerprints(other);
    for (const [route, list] of Object.entries(all))
      for (const { path, get, body, sent = [] } of list) {
        const res = get
          ? await jar.get(path, { timeout: 60_000 })
          : await jar.post(path, { data: body, timeout: 60_000 });
        const text = await res.text();
        const line = `${get ? "GET" : "POST"} ${path} ${JSON.stringify(body ?? {}).slice(46, 160)}: ${res.status()} ${text.slice(0, 120)}`;
        if (process.env.M13_SHOW) console.log(line);
        if (res.ok() && othersIn(text, own).length) good += 1;
        const asked = [
          ...sent,
          ...(["/api/export/company", "/activity/download"].includes(route)
            ? everSent
            : (JSON.stringify(body ?? {}).match(UUID) ?? [])),
        ];
        const found = othersIn(text, other, asked);
        if (found.length) wrong.push(`${line}\n   shows ${found.slice(0, 5).join(", ")}`);
        if (route.startsWith("/api/platform/") && res.status() !== 403)
          wrong.push(`${line}\n   the console must refuse`);
        if (res.status() >= 500) wrong.push(`${line}\n   broke`);
      }
    for (const path of timer) expect((await jar.get(path)).status(), path).toBe(403);
    const after = fingerprints(other);
    for (const [table, mark] of Object.entries(after))
      if (before[table] !== mark) wrong.push(`${table} of the other company changed`);
    expect(wrong, wrong.join("\n")).toEqual([]);
    // The same search finds the own company's records in the answers, so it can find.
    expect(good).toBeGreaterThan(5);
    await jar.dispose();
  });
}

test("a customer's link shows its own company only", async ({ playwright, baseURL }) => {
  test.setTimeout(300_000);
  const visitor = await playwright.request.newContext({ baseURL });
  const wrong: string[] = [];
  for (const { own, other } of companies) {
    const name = one(
      `select b.trade_name from public.branches b join public.tracking_links l on l.branch_id = b.id where l.id = md5('tracking_links${own}')::uuid`,
    );
    for (const path of [
      ...["b", "l", "r", "t", "w"].map((k) => `/${k}/${code(k, own)}`),
      `/api/track/${code("t", own)}`,
      `/api/track/${code("t", own)}/photo`,
      `/link/${code("x", own)}`,
    ]) {
      const page = await read(visitor, path);
      expect(page.status, path).toBeLessThan(500);
      const found = othersIn(page.text, other);
      if (found.length) wrong.push(`${path} shows ${found.join(", ")}`);
      if (!/photo|\/link\//.test(path) && !page.text.includes(name))
        wrong.push(`${path} does not open`);
    }
  }
  expect(wrong, wrong.join("\n")).toEqual([]);
  await visitor.dispose();
});
