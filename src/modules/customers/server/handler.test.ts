import { describe, expect, it, vi } from "vitest";
import { handleCustomers, type Who } from "./handler";
import {
  createSupabaseCustomersRepository,
  processFileRemovals,
  type CustomersServer,
  type SupabaseLike,
} from "../data/supabase";
import { CustomersError } from "../types";

const TENANT = "d1000000-0000-4000-8000-000000000000";
const C1 = "d1d00000-0000-4000-8000-000000000001";
const C2 = "d1d00000-0000-4000-8000-000000000002";

const owner: Who = { tenantId: TENANT, isOwner: true, permissions: {} };
const reception: Who = {
  tenantId: TENANT,
  isOwner: false,
  permissions: { "customers.view": "full", "customers.edit": "full" },
};
const field: Who = { tenantId: TENANT, isOwner: false, permissions: { "customers.view": "own" } };

function fakeRepo(): CustomersServer {
  const r: Record<string, unknown> = {};
  for (const m of [
    "find",
    "listExtras",
    "byMobile",
    "get",
    "create",
    "update",
    "addAddress",
    "updateAddress",
    "deleteAddress",
    "addNote",
    "editNote",
    "deleteNote",
    "addFlag",
    "removeFlag",
    "startPhoto",
    "abandonPhoto",
    "deletePhoto",
    "photoUrl",
    "flagTypes",
    "saveFlagType",
    "branches",
    "changeMobile",
    "mergePreview",
    "merge",
    "anonymise",
    "openWork",
    "fileRemovals",
    "retryFileRemovals",
    "importRows",
  ])
    r[m] = vi.fn(async () => (m === "fileRemovals" || m === "find" ? [] : {}));
  return r as unknown as CustomersServer;
}

describe("customers route handler", () => {
  it.each(["find", "get", "byMobile", "history", "listExtras", "photoUrl"])(
    "refuses %s to somebody who may only open the customer flags",
    async (op) => {
      const repo = fakeRepo();
      const flags: Who = {
        tenantId: TENANT,
        isOwner: false,
        permissions: { "settings.customer_flags.view": "full" },
      };
      const res = await handleCustomers(flags, repo, { op, args: [C1] });
      expect(res.status).toBe(403);
      for (const [name, fn] of Object.entries(repo))
        expect(fn, `${name} was called`).not.toHaveBeenCalled();
    },
  );

  it("answers that the details were removed even when the waiting list cannot be read (R5)", async () => {
    const repo = fakeRepo();
    (repo.fileRemovals as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      new CustomersError("Storage unavailable", null),
    );
    const res = await handleCustomers(owner, repo, {
      op: "anonymise",
      id: C1,
      reason: "Asked",
      confirm: "REMOVE",
    });
    expect(res).toEqual({ status: 200, body: { waiting: null } });
  });

  it("checks the screen permission before calling the database", async () => {
    const repo = fakeRepo();
    for (const body of [
      { op: "merge", keepId: C1, mergeId: C2, reason: "x" },
      { op: "anonymise", id: C1, reason: "x", confirm: "REMOVE" },
      { op: "changeMobile", id: C1, mobile: "9847012345", reason: "x" },
      { op: "importRows", rows: [], dryRun: true },
      { op: "removeFlag", id: C1, reason: "x" },
      { op: "saveFlagType", input: { name: "VIP" } },
      { op: "openWork", customerId: C1 },
      { op: "fileRemovals", customerId: C1 },
    ])
      expect((await handleCustomers(reception, repo, body)).status).toBe(403);
    expect(
      (await handleCustomers(field, repo, { op: "create", input: { mobile: "1", name: "x" } }))
        .status,
    ).toBe(403);
    expect(repo.merge).not.toHaveBeenCalled();
    expect(repo.anonymise).not.toHaveBeenCalled();
  });

  it("directory extras: needs View customers, takes at most 200 ids, and only ids (DL-2201)", async () => {
    const repo = fakeRepo();
    const nobody: Who = { tenantId: TENANT, isOwner: false, permissions: {} };
    expect((await handleCustomers(nobody, repo, { op: "listExtras", ids: [C1] })).status).toBe(403);
    expect(repo.listExtras).not.toHaveBeenCalled();
    for (const ids of [undefined, "x", [C1, "not-an-id"], Array.from({ length: 201 }, () => C1)])
      expect((await handleCustomers(owner, repo, { op: "listExtras", ids })).status).toBe(400);
    expect((await handleCustomers(field, repo, { op: "listExtras", ids: [C1, C2] })).status).toBe(
      200,
    );
    expect(repo.listExtras).toHaveBeenCalledWith([C1, C2]);
  });

  it("refuses fields a person may never send", async () => {
    const repo = fakeRepo();
    const tries = [
      { op: "update", id: C1, patch: { status: "merged" } },
      { op: "update", id: C1, patch: { tenant_id: TENANT } },
      { op: "update", id: C1, patch: { mobile: "9847012345" } },
      { op: "create", input: { mobile: "9847012345", name: "A", tenant_id: TENANT } },
      { op: "addAddress", customerId: C1, input: { address_text: "x", erased_at: "now" } },
      { op: "get", id: "not-an-id" },
      { op: "nope" },
    ];
    for (const body of tries) expect((await handleCustomers(owner, repo, body)).status).toBe(400);
    expect(repo.update).not.toHaveBeenCalled();
  });

  it("refuses an import over 5,000 rows", async () => {
    const rows = Array.from({ length: 5001 }, () => ({ mobile: "9847012345", name: "x" }));
    expect(
      (await handleCustomers(owner, fakeRepo(), { op: "importRows", rows, dryRun: true })).status,
    ).toBe(400);
  });

  it("passes the import's branch on, and refuses one that is not an id (DL-5417)", async () => {
    const repo = fakeRepo();
    const rows = [{ mobile: "9847012345", name: "x" }];
    await handleCustomers(owner, repo, { op: "importRows", rows, dryRun: true, branchId: C1 });
    expect(repo.importRows).toHaveBeenCalledWith(rows, true, C1);
    await handleCustomers(owner, repo, { op: "importRows", rows, dryRun: true });
    expect(repo.importRows).toHaveBeenLastCalledWith(rows, true, null);
    expect(
      (await handleCustomers(owner, repo, { op: "importRows", rows, dryRun: true, branchId: "x" }))
        .status,
    ).toBe(400);
  });

  it("turns database refusals into plain answers and hides technical wording", async () => {
    const repo = fakeRepo();
    (repo.update as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      new CustomersError(
        'new row violates row-level security policy for table "customers"',
        "42501",
      ),
    );
    expect(
      (await handleCustomers(owner, repo, { op: "update", id: C1, patch: { name: "x" } })).status,
    ).toBe(403);
    (repo.changeMobile as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      new CustomersError("This number belongs to another customer.", "23505", C2),
    );
    const dup = await handleCustomers(owner, repo, {
      op: "changeMobile",
      id: C1,
      mobile: "9847012345",
      reason: "New phone",
    });
    expect(dup).toEqual({
      status: 409,
      body: {
        error: "duplicate",
        message: "This number belongs to another customer.",
        existingId: C2,
      },
    });
    (repo.update as ReturnType<typeof vi.fn>).mockRejectedValueOnce(
      new CustomersError('null value in column "name" violates not-null constraint', "23502"),
    );
    expect(
      (await handleCustomers(owner, repo, { op: "update", id: C1, patch: { name: "" } })).body,
    ).toEqual({
      error: "invalid",
    });
  });

  it("after removing details, answers with the files still waiting", async () => {
    const repo = fakeRepo();
    const res = await handleCustomers(owner, repo, {
      op: "anonymise",
      id: C1,
      reason: "Asked",
      confirm: "REMOVE",
    });
    expect(res).toEqual({ status: 200, body: { waiting: [] } });
    expect(repo.anonymise).toHaveBeenCalledWith(C1, "Asked", "REMOVE");
  });
});

/** A fake Supabase client recording what it was asked. */
function fakeClient(
  opts: {
    signFails?: boolean;
    removeError?: string;
    confirmFails?: boolean;
    nothingChanged?: boolean;
  } = {},
) {
  const inserts: Array<{ table: string; row: Record<string, unknown> }> = [];
  const updates: Array<{ table: string; patch: Record<string, unknown> }> = [];
  const rpcs: Array<{ name: string; args: Record<string, unknown> }> = [];
  let open = [
    {
      id: "r1",
      customer_id: C1,
      storage_path: `${TENANT}/customers/${C1}/a.jpg`,
      status: "pending",
    },
  ];
  const q = (data: unknown) => {
    const p: Record<string, unknown> = {
      then: (f: (v: unknown) => unknown) => Promise.resolve({ data, error: null }).then(f),
    };
    for (const m of ["eq", "is", "order", "select"]) p[m] = () => p;
    p.single = () => Promise.resolve({ data, error: null });
    p.maybeSingle = () => Promise.resolve({ data, error: null });
    return p;
  };
  const client = {
    from: (table: string) => ({
      select: () => q([]),
      insert: (row: Record<string, unknown>) => {
        inserts.push({ table, row });
        return q({ id: "a1", ...row });
      },
      update: (patch: Record<string, unknown>) => {
        updates.push({ table, patch });
        return q([]);
      },
    }),
    rpc: async (name: string, args: Record<string, unknown>) => {
      // Changes arrive through the keyed doors (standard 1.3); recorded as the plain write.
      if (name === "keyed_write") {
        const row = args.p_row as Record<string, unknown>;
        if (args.p_op === "insert") {
          inserts.push({ table: String(args.p_table), row });
          return { data: { id: "a1", ...row }, error: null };
        }
        updates.push({ table: String(args.p_table), patch: row });
        if (opts.nothingChanged) return { data: null, error: null };
        return { data: { id: args.p_id }, error: null };
      }
      if (name === "keyed_rpc") {
        name = String(args.p_fn);
        args = args.p_args as Record<string, unknown>;
      }
      rpcs.push({ name, args });
      if (name === "open_file_removals") return { data: open, error: null };
      if (name === "confirm_file_removal") {
        if (opts.confirmFails) return { data: null, error: { message: "timeout", code: "57014" } };
        if (!opts.removeError) open = [];
        return { data: opts.removeError ? "pending" : "removed", error: null };
      }
      return { data: {}, error: null };
    },
    storage: {
      from: () => ({
        upload: async () => ({ data: null, error: null }),
        createSignedUrl: async () => ({ data: { signedUrl: "https://x/read" }, error: null }),
        createSignedUploadUrl: async () =>
          opts.signFails
            ? { data: null, error: { message: "denied" } }
            : { data: { signedUrl: "https://x/upload?token=t" }, error: null },
        remove: async () => ({
          data: null,
          error: opts.removeError ? { message: opts.removeError } : null,
        }),
      }),
    },
  };
  return { client: client as unknown as SupabaseLike, inserts, updates, rpcs };
}

const KEY = "33333333-3333-4333-8333-333333333333";

describe("server repository", () => {
  it("refuses every change without the screen's one-time key; reads need none (standard 1.3)", async () => {
    const f = fakeClient();
    const repo = createSupabaseCustomersRepository(f.client, TENANT);
    await expect(repo.addNote(C1, "x")).rejects.toThrow(/Refresh the page/);
    await expect(repo.update(C1, { name: "x" })).rejects.toThrow(/Refresh the page/);
    await expect(repo.changeMobile(C1, "9847012345", "x")).rejects.toThrow(/Refresh the page/);
    await expect(
      repo.startPhoto(C1, { name: "a.jpg", type: "image/jpeg", size: 10 }),
    ).rejects.toThrow(/Refresh the page/);
    expect(f.inserts).toEqual([]);
    expect(f.updates).toEqual([]);
    expect(await repo.flagTypes()).toEqual([]);
  });

  it("answers 'not found', never 'saved', when a change met no record (DL-5260)", async () => {
    const owner = { tenantId: TENANT, isOwner: true, permissions: {} };
    const id = "44444444-4444-4444-8444-444444444444";
    const changes: Record<string, unknown>[] = [
      { op: "update", id, patch: { name: "x" } },
      { op: "updateAddress", id, patch: { landmark: "x" } },
      { op: "deleteAddress", id, reason: "x" },
      { op: "saveFlagType", input: { id, name: "x" } },
      { op: "editNote", id, body: "x" },
      { op: "deleteNote", id, reason: "x" },
      { op: "deletePhoto", id, reason: "x" },
      { op: "removeFlag", id, reason: "x" },
    ];
    for (const body of changes) {
      const answer = async (nothingChanged: boolean) => {
        const { client } = fakeClient({ nothingChanged });
        const repo = createSupabaseCustomersRepository(client, TENANT, undefined, KEY);
        return handleCustomers(owner, repo, body);
      };
      expect(await answer(true), String(body.op)).toEqual({
        status: 404,
        body: { error: "not_found" },
      });
      expect((await answer(false)).status, String(body.op)).toBe(200);
    }
  });

  it("gives each save of one request its own key made from the request's key, the same every time", async () => {
    const seen: string[][] = [];
    for (let i = 0; i < 2; i++) {
      const keys: string[] = [];
      const client = {
        ...fakeClient().client,
        rpc: async (_n: string, a: Record<string, unknown>) => (
          keys.push(String(a.p_request_key)),
          { data: { id: "a1" }, error: null }
        ),
      } as unknown as SupabaseLike;
      const repo = createSupabaseCustomersRepository(client, TENANT, undefined, KEY);
      await repo.addNote(C1, "x");
      await repo.editNote("n1", "y");
      seen.push(keys);
    }
    expect(seen[0]).toEqual(seen[1]);
    expect(new Set(seen[0]).size).toBe(2);
    expect(
      seen[0]!.every((k) =>
        /^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(k),
      ),
    ).toBe(true);
  });

  it("stores a file under a random name only, never the original name (B1)", async () => {
    const f = fakeClient();
    const repo = createSupabaseCustomersRepository(f.client, TENANT, undefined, KEY);
    const r = await repo.startPhoto(C1, {
      name: "Anita Varghese prescription.jpg",
      type: "image/jpeg",
      size: 1000,
    });
    const path = String(f.inserts[0]!.row.storage_path);
    expect(path).toMatch(new RegExp(`^${TENANT}/customers/${C1}/[0-9a-f-]{36}\\.jpg$`));
    expect(path).not.toMatch(/Anita/);
    expect(r.uploadUrl).toBe("https://x/upload?token=t");
  });

  it("puts the record in the recycle bin when the upload link cannot be made (S6)", async () => {
    const f = fakeClient({ signFails: true });
    const repo = createSupabaseCustomersRepository(f.client, TENANT, undefined, KEY);
    await expect(
      repo.startPhoto(C1, { name: "a.jpg", type: "image/jpeg", size: 10 }),
    ).rejects.toThrow();
    expect(f.updates[0]!.patch.delete_reason).toBe("Upload did not finish");
  });

  it("refuses other file types and files over 5 MB", async () => {
    const repo = createSupabaseCustomersRepository(fakeClient().client, TENANT);
    await expect(
      repo.startPhoto(C1, { name: "a.exe", type: "application/x-msdownload", size: 10 }),
    ).rejects.toThrow();
    await expect(
      repo.startPhoto(C1, { name: "a.jpg", type: "image/jpeg", size: 6e6 }),
    ).rejects.toThrow();
  });

  it("expands a short map link on the server and never sends coordinates (S4, DL-060)", async () => {
    const f = fakeClient();
    const expand = vi.fn(async () => "https://www.google.com/maps/place/x/@9.98,76.28,17z");
    const repo = createSupabaseCustomersRepository(f.client, TENANT, expand, KEY);
    await repo.addAddress(C1, {
      label: "home",
      address_text: "1 Road",
      pin_code: "682016",
      map_link: "https://maps.app.goo.gl/abc",
      latitude: 1.5,
      longitude: 2.5,
    });
    expect(expand).toHaveBeenCalledWith("https://maps.app.goo.gl/abc");
    const row = f.inserts[0]!.row;
    expect(row.map_link).toBe("https://www.google.com/maps/place/x/@9.98,76.28,17z");
    expect("latitude" in row || "longitude" in row).toBe(false);
  });

  it("refuses a short link it cannot read, with a clear message", async () => {
    const repo = createSupabaseCustomersRepository(fakeClient().client, TENANT, async () => null);
    await expect(
      repo.addAddress(C1, {
        label: "home",
        address_text: "1 Road",
        pin_code: "682016",
        map_link: "https://maps.app.goo.gl/abc",
      }),
    ).rejects.toThrow(/short map link could not be read/);
  });

  it("records a storage failure instead of hiding it, and keeps the file waiting (B1)", async () => {
    const f = fakeClient({ removeError: "Storage unavailable" });
    const waiting = await processFileRemovals(f.client, C1);
    expect(f.rpcs.find((r) => r.name === "confirm_file_removal")!.args).toEqual({
      p_id: "r1",
      p_error: "Storage unavailable",
    });
    expect(waiting).toHaveLength(1);
    expect("storage_path" in waiting[0]!).toBe(false);
  });

  it("removing details succeeds even when deleting the files fails afterwards (R5)", async () => {
    const f = fakeClient({ confirmFails: true });
    const repo = createSupabaseCustomersRepository(f.client, TENANT, undefined, KEY);
    await expect(repo.anonymise(C1, "Asked", "REMOVE")).resolves.toBeUndefined();
    expect(f.rpcs[0]!.name).toBe("anonymise_customer");
  });

  it("first puts back on the list any file that arrived after its removal (R2)", async () => {
    const f = fakeClient();
    await processFileRemovals(f.client, null);
    expect(f.rpcs[0]).toEqual({ name: "reopen_late_file_removals", args: { p_customer_id: null } });
  });

  it("confirms each removal with the database, which checks the file is really gone", async () => {
    const f = fakeClient();
    expect(await processFileRemovals(f.client, null)).toEqual([]);
    expect(f.rpcs.filter((r) => r.name === "confirm_file_removal")).toHaveLength(1);
  });
});
