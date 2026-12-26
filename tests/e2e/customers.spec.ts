import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { expect, test, type APIRequestContext } from "@playwright/test";
import { DEMO_TENANT, signIn } from "./people";

// The customer screens' route (/api/customers) on a real local Supabase with storage: separation
// and permissions through the route, and the full life of a stored file, including its real
// deletion from storage when a customer's details are removed (review finding B1).
test.describe.configure({ mode: "serial" });

const ANITA = "d1d00000-0000-4000-8000-000000000001";
const B_CUSTOMER = "e2d00000-0000-4000-8000-000000000001";
const B_ADDRESS = "e2d10000-0000-4000-8000-000000000001";

function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

async function call(jar: APIRequestContext, body: Record<string, unknown>) {
  const res = await jar.post("/api/customers", { data: { requestKey: randomUUID(), ...body } });
  return { status: res.status(), body: (await res.json()) as Record<string, unknown> };
}

const randomMobile = () => `9${String(Math.floor(Math.random() * 1e9)).padStart(9, "0")}`;

test("each company sees only its own customers through the route", async ({ baseURL }) => {
  const owner = await signIn(baseURL!, "demo.owner");
  const other = await signIn(baseURL!, "sept.owner");
  expect((await call(owner, { op: "get", id: ANITA })).body.detail).toBeTruthy();
  expect((await call(other, { op: "get", id: ANITA })).body.detail).toBeNull();
  expect((await call(owner, { op: "get", id: B_CUSTOMER })).body.detail).toBeNull();
  const found = await call(other, { op: "find", params: { query: "9811100001" } });
  expect((found.body.rows as Array<{ id: string }>).map((r) => r.id)).toEqual([B_CUSTOMER]);
  await owner.dispose();
  await other.dispose();
});

test("a change that meets no record of the company answers 'not found', never 'saved' (DL-5260)", async ({
  baseURL,
}) => {
  const owner = await signIn(baseURL!, "demo.owner");
  const nobody = randomUUID();
  const theirs = () =>
    sql(
      `select row(c.name, a.landmark, a.deleted_at)::text from public.customers c, public.customer_addresses a
        where c.id = '${B_CUSTOMER}' and a.id = '${B_ADDRESS}'`,
    );
  const before = theirs();
  expect(before).toBeTruthy();
  // Nobody's record, then a record of another company: the answer is the same.
  for (const [customer, address] of [
    [nobody, nobody],
    [B_CUSTOMER, B_ADDRESS],
  ])
    for (const body of [
      { op: "update", id: customer, patch: { name: "Changed" } },
      { op: "updateAddress", id: address, patch: { landmark: "Changed" } },
      { op: "deleteAddress", id: address, reason: "Not needed" },
      { op: "saveFlagType", input: { id: customer, name: "Changed" } },
    ])
      expect(await call(owner, body), `${body.op} ${address}`).toEqual({
        status: 404,
        body: { error: "not_found" },
      });
  expect(theirs()).toBe(before);

  // A real one is still changed and removed.
  const added = await call(owner, {
    op: "addAddress",
    customerId: ANITA,
    input: { label: "other", label_text: "Gate", address_text: "2 Road", pin_code: "682016" },
  });
  expect(added.status).toBe(200);
  const id = (added.body.address as { id: string }).id;
  const ok = { status: 200, body: { ok: true } };
  expect(await call(owner, { op: "updateAddress", id, patch: { landmark: "Park" } })).toEqual(ok);
  expect(await call(owner, { op: "deleteAddress", id, reason: "Not needed" })).toEqual(ok);
  await owner.dispose();
});

test("field staff without own jobs see no customers; a receptionist cannot merge or remove", async ({
  baseURL,
}) => {
  const field = await signIn(baseURL!, "demo.field1");
  const rows = (await call(field, { op: "find", params: {} })).body.rows as unknown[];
  expect(rows).toEqual([]);
  await field.dispose();
  const desk = await signIn(baseURL!, "demo.reception");
  expect(
    (await call(desk, { op: "anonymise", id: ANITA, reason: "x", confirm: "REMOVE" })).status,
  ).toBe(403);
  await desk.dispose();
});

test("phone and map link rules hold through the route (S3, S4)", async ({ baseURL }) => {
  const desk = await signIn(baseURL!, "demo.reception");
  const bad = await call(desk, { op: "create", input: { mobile: "98470 1234", name: "Nine" } });
  expect(bad.status).toBe(400);
  expect(String(bad.body.message)).toMatch(/10-digit/);
  const evil = await call(desk, {
    op: "addAddress",
    customerId: ANITA,
    input: {
      label: "home",
      address_text: "x",
      pin_code: "682016",
      map_link: "https://evil.example/x",
    },
  });
  expect(evil.status).toBe(400);
  await desk.dispose();
});

test("a photo's file is really deleted from storage when the customer's details are removed (B1)", async ({
  baseURL,
}) => {
  const owner = await signIn(baseURL!, "demo.owner");
  const created = await call(owner, {
    op: "create",
    input: { mobile: randomMobile(), name: "Storage Test Person", source: "phone" },
  });
  expect(created.status).toBe(200);
  const id = String(created.body.id);

  const started = await call(owner, {
    op: "startPhoto",
    customerId: id,
    file: { name: "Storage Test Person prescription.jpg", type: "image/jpeg", size: 4 },
  });
  expect(started.status).toBe(200);
  const attachment = started.body.attachment as { id: string; storage_path: string };
  expect(attachment.storage_path).toMatch(
    new RegExp(`^${DEMO_TENANT}/customers/${id}/[0-9a-f-]{36}\\.jpg$`),
  );
  const put = await fetch(String(started.body.uploadUrl), {
    method: "PUT",
    headers: { "content-type": "image/jpeg", "x-upsert": "false" },
    body: new Uint8Array([0xff, 0xd8, 0xff, 0xd9]),
  });
  expect(put.ok).toBe(true);
  expect(
    sql(`select count(*) from storage.objects where name like '${DEMO_TENANT}/customers/${id}/%'`),
  ).toBe("1");
  const link = await call(owner, { op: "photoUrl", id: attachment.id });
  expect(String(link.body.url)).toContain("token=");

  const removed = await call(owner, {
    op: "anonymise",
    id,
    reason: "Asked to be forgotten",
    confirm: "REMOVE",
  });
  expect(removed).toEqual({ status: 200, body: { waiting: [] } });
  expect(
    sql(`select count(*) from storage.objects where name like '${DEMO_TENANT}/customers/${id}/%'`),
  ).toBe("0");
  expect(sql(`select status from public.file_removals where customer_id = '${id}'`)).toBe(
    "removed",
  );
  expect(
    sql(
      `select count(*) from public.attachments where customer_id = '${id}' and file_name is not null`,
    ),
  ).toBe("0");

  // Nothing new can go into the removed customer's folder (S6).
  const again = await call(owner, {
    op: "startPhoto",
    customerId: id,
    file: { name: "x.jpg", type: "image/jpeg", size: 4 },
  });
  expect(again.status).toBe(403);
  await owner.dispose();
});

test("the scheduled removal job refuses callers without the secret", async ({ baseURL }) => {
  const res = await fetch(`${baseURL}/api/cron/file-removals`, {
    headers: { authorization: "Bearer guess" },
  });
  expect(res.status).toBe(403);
});
