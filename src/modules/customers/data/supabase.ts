// Server side of the customers door. Used only by the /api/customers route (acting as the signed-in
// person, so row level security and the database rules check everything again) and by the
// scheduled file-removal job. Never imported by the browser.
import type { CustomersRepository } from "./repository";
import {
  CustomersError,
  NOT_FOUND,
  type Address,
  type AddressInput,
  type Attachment,
  type Customer,
  type CustomerDetail,
  type CustomerFlag,
  type CustomerListRow,
  type CustomerListExtras,
  type FileRemoval,
  type FlagType,
  type Note,
} from "../types";
import { expandShortMapLink, isShortMapLink } from "../lib/mapLink";
import { omit } from "../lib/omit";
import { partKeyOf } from "@/core/idempotency/key";

interface DbError {
  message: string;
  code?: string;
  hint?: string | null;
}
interface Result<T> {
  data: T | null;
  error: DbError | null;
}
interface Query<T> extends PromiseLike<Result<T>> {
  eq(col: string, value: unknown): Query<T>;
  is(col: string, value: null): Query<T>;
  order(col: string, opts?: { ascending?: boolean }): Query<T>;
  single(): PromiseLike<Result<T extends Array<infer R> ? R : T>>;
  maybeSingle(): PromiseLike<Result<(T extends Array<infer R> ? R : T) | null>>;
  select(columns?: string): Query<T>;
}

/**
 * The smallest part of the Supabase browser client this module uses. The real client (created by
 * the access module with the signed-in session) satisfies it, so this file needs no extra package.
 */
export interface SupabaseLike {
  from(table: string): {
    select(columns?: string): Query<Record<string, unknown>[]>;
    insert(row: Record<string, unknown>): Query<Record<string, unknown>[]>;
    update(patch: Record<string, unknown>): Query<Record<string, unknown>[]>;
  };
  rpc(name: string, args: Record<string, unknown>): PromiseLike<Result<unknown>>;
  storage: {
    from(bucket: string): {
      upload(
        path: string,
        file: File,
        opts?: { contentType?: string; upsert?: boolean },
      ): PromiseLike<Result<unknown>>;
      createSignedUrl(path: string, seconds: number): PromiseLike<Result<{ signedUrl: string }>>;
      createSignedUploadUrl(path: string): PromiseLike<Result<{ signedUrl: string }>>;
      remove(paths: string[]): PromiseLike<Result<unknown>>;
    };
  };
}

function fail(e: DbError): never {
  throw new CustomersError(e.message, e.code ?? null, e.hint ?? null);
}
function ok<T>(r: Result<T>): T {
  if (r.error) fail(r.error);
  return r.data as T;
}

const BUCKET = "attachments";
const SIGNED_LINK_SECONDS = 600;

const EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "application/pdf": "pdf",
};
export const PHOTO_TYPES = Object.keys(EXTENSIONS);
export const MAX_PHOTO_BYTES = 5 * 1024 * 1024;

/**
 * Deletes the queued files (of one customer, or of everyone for the scheduled job) and records
 * each attempt. The database marks a file removed only once storage no longer has it, so a silent
 * storage failure stays visible and is tried again (DL-053). Returns what is still waiting.
 */
export async function processFileRemovals(
  client: SupabaseLike,
  customerId: string | null,
): Promise<FileRemoval[]> {
  const open = async () =>
    ok(
      await client.rpc("open_file_removals", { p_customer_id: customerId, p_limit: 200 }),
    ) as Array<FileRemoval & { storage_path: string }>;
  // A file can land after its removal through an upload link handed out earlier (R2).
  ok(await client.rpc("reopen_late_file_removals", { p_customer_id: customerId }));
  const rows = await open();
  if (!rows.length) return [];
  let error: string | null = null;
  try {
    const r = await client.storage.from(BUCKET).remove(rows.map((x) => x.storage_path));
    error = r.error?.message ?? null;
  } catch (e) {
    error = e instanceof Error ? e.message : "Storage did not answer.";
  }
  for (const row of rows) {
    ok(await client.rpc("confirm_file_removal", { p_id: row.id, p_error: error }));
  }
  return (await open()).map((r) => omit(r, "storage_path"));
}

/** The server's extra calls, besides the shared repository ones. */
export interface CustomersServer extends Omit<CustomersRepository, "addPhoto" | "photoUrl"> {
  /** Adds the file record first, then returns a one-time upload link for that path only. */
  startPhoto(
    customerId: string,
    file: { name: string; type: string; size: number },
  ): Promise<{ attachment: Attachment; uploadUrl: string }>;
  /** The upload did not finish: the record goes to the recycle bin. */
  abandonPhoto(id: string): Promise<void>;
  photoUrl(attachmentId: string): Promise<string | null>;
}

/**
 * What the customer page shows of each table, and nothing more. A column missing here, or one that
 * is in no type, does not compile.
 */
const named = <T>(columns: Record<keyof T, true>) => Object.keys(columns).join(", ");
const CUSTOMER = named<Customer>({
  id: true,
  name: true,
  mobile: true,
  alternate_phone: true,
  gender: true,
  date_of_birth: true,
  preferred_branch_id: true,
  source: true,
  status: true,
  merged_into_customer_id: true,
  last_job_at: true,
  created_at: true,
  created_by: true,
});
const ADDRESS = named<Address>({
  id: true,
  customer_id: true,
  label: true,
  label_text: true,
  address_text: true,
  address_line1: true,
  address_line2: true,
  address_line3: true,
  city: true,
  state_code: true,
  country_code: true,
  map_link: true,
  landmark: true,
  pin_code: true,
  latitude: true,
  longitude: true,
  location_source: true,
  is_default: true,
  deleted_at: true,
  erased_at: true,
  created_at: true,
});
const NOTE = named<Note>({
  id: true,
  customer_id: true,
  body: true,
  created_at: true,
  created_by: true,
  deleted_at: true,
  erased_at: true,
});
const FLAG = named<CustomerFlag>({
  id: true,
  customer_id: true,
  flag_type_id: true,
  created_at: true,
  removed_at: true,
  remove_reason: true,
});
const PHOTO = named<Attachment>({
  id: true,
  customer_id: true,
  file_name: true,
  mime_type: true,
  size_bytes: true,
  storage_path: true,
  created_at: true,
  created_by: true,
  deleted_at: true,
  erased_at: true,
});
const FLAG_TYPE = named<FlagType>({
  id: true,
  name: true,
  tone: true,
  is_active: true,
  stops_contact: true,
  sort_order: true,
});

/**
 * Short links are expanded on the server to the full Google Maps link (DL-060). The database
 * reads the coordinates from that link; coordinates sent by anyone are never used (S4).
 */
async function cleanAddress<T extends Partial<AddressInput>>(
  input: T,
  expand: (link: string) => Promise<string | null>,
): Promise<Omit<T, "latitude" | "longitude">> {
  const rest = omit(input, "latitude", "longitude");
  const link = typeof rest.map_link === "string" ? rest.map_link.trim() : rest.map_link;
  if (link && isShortMapLink(link)) {
    const full = await expand(link);
    if (!full)
      throw new CustomersError(
        "This short map link could not be read. Open it in Google Maps and paste the full link instead.",
        "22023",
      );
    return { ...rest, map_link: full };
  }
  return rest;
}

/**
 * requestKey: the screen's one-time key for this request (standard 1.3). With it, every save goes
 * through the database's keyed doors (keyed_write, keyed_rpc): each save of the request gets its
 * own key made from it, in order, so the same request again saves nothing and gets the first
 * answers. Without a key, every change is refused here; reads need none.
 */
export function createSupabaseCustomersRepository(
  client: SupabaseLike,
  tenantId: string,
  expand: (link: string) => Promise<string | null> = (l) => expandShortMapLink(l),
  requestKey: string | null = null,
): CustomersServer {
  let saves = 0;
  // No key: a change is refused here (the database refuses one too); reads need none.
  const nextKey = () => {
    if (!requestKey) throw new CustomersError("Refresh the page and try again.", "22023");
    return partKeyOf(requestKey, `save:${saves++}`);
  };
  const rpc = async <T>(name: string, args: Record<string, unknown>) =>
    ok(await client.rpc(name, args)) as T;
  /** A function that saves: through keyed_rpc when the request has a key. */
  const saveRpc = async <T>(name: string, args: Record<string, unknown>) => {
    const key = await nextKey();
    return ok(await client.rpc("keyed_rpc", { p_fn: name, p_args: args, p_request_key: key })) as T;
  };
  const update = async (table: string, id: string, patch: Record<string, unknown>) => {
    const key = await nextKey();
    const saved = ok(
      await client.rpc("keyed_write", {
        p_table: table,
        p_op: "update",
        p_id: id,
        p_row: patch,
        p_request_key: key,
      }),
    );
    // Row security hides a record of another company, or one the person may not change, and the
    // database then changes nothing without an error. That is never answered with "saved" (DL-5260).
    if (!saved) throw new CustomersError("Nothing was changed.", NOT_FOUND);
  };
  const insert = async <T>(table: string, row: Record<string, unknown>) => {
    const key = await nextKey();
    const saved = ok(
      await client.rpc("keyed_write", {
        p_table: table,
        p_op: "insert",
        p_id: null,
        p_row: { tenant_id: tenantId, ...row },
        p_request_key: key,
      }),
    );
    if (!saved) fail({ message: "No data returned." });
    return saved as T;
  };

  return {
    async find(p) {
      return rpc<CustomerListRow[]>("find_customers", {
        p_query: p.query ?? null,
        p_branch_id: p.branchId ?? null,
        p_flag_type_id: p.flagTypeId ?? null,
        p_last_job: p.lastJob ?? "any",
        p_sort: p.sort ?? "recent",
        p_limit: p.limit ?? 50,
        p_offset: p.offset ?? 0,
      });
    },
    async listExtras(ids) {
      if (ids.length === 0) return { points_on: false, members_on: false, rows: [] };
      const r = await rpc<CustomerListExtras | null>("customer_list_extras", {
        p_customer_ids: ids,
      });
      return r ?? { points_on: false, members_on: false, rows: [] };
    },
    async byMobile(mobile) {
      return rpc("customer_by_mobile", { p_mobile: mobile });
    },
    async history(id, limit) {
      return rpc("customer_history", { p_customer_id: id, p_limit: limit });
    },
    async get(id) {
      const customer = ok(
        await client.from("customers").select(CUSTOMER).eq("id", id).maybeSingle(),
      );
      if (!customer) return null;
      const [addresses, notes, flags, attachments] = await Promise.all([
        client.from("customer_addresses").select(ADDRESS).eq("customer_id", id).order("created_at"),
        client
          .from("customer_notes")
          .select(NOTE)
          .eq("customer_id", id)
          .order("created_at", { ascending: false }),
        client.from("customer_flags").select(FLAG).eq("customer_id", id).order("created_at"),
        client
          .from("attachments")
          .select(PHOTO)
          .eq("customer_id", id)
          .order("created_at", { ascending: false }),
      ]);
      return {
        customer,
        addresses: ok(addresses),
        notes: ok(notes),
        flags: ok(flags),
        attachments: ok(attachments),
      } as unknown as CustomerDetail;
    },
    async create(input) {
      const rows = await saveRpc<Array<{ customer_id: string; is_existing: boolean }>>(
        "create_customer",
        {
          p_mobile: input.mobile,
          p_name: input.name,
          p_source: input.source,
          p_preferred_branch_id: input.preferred_branch_id ?? null,
          p_alternate_phone: input.alternate_phone ?? null,
          p_gender: input.gender ?? "not_given",
          p_date_of_birth: input.date_of_birth ?? null,
          p_address: input.address ? await cleanAddress(input.address, expand) : null,
        },
      );
      const r = rows[0]!;
      return { id: r.customer_id, isExisting: r.is_existing };
    },
    async update(id, patch) {
      await update("customers", id, patch);
    },
    async addAddress(customerId, input) {
      return insert<Address>("customer_addresses", {
        customer_id: customerId,
        ...(await cleanAddress(input, expand)),
      });
    },
    async updateAddress(id, patch) {
      await update("customer_addresses", id, await cleanAddress(patch, expand));
    },
    async deleteAddress(id, reason) {
      await update("customer_addresses", id, {
        deleted_at: new Date().toISOString(),
        delete_reason: reason,
      });
    },
    async addNote(customerId, body) {
      return insert<Note>("customer_notes", { customer_id: customerId, body });
    },
    async editNote(id, body) {
      await update("customer_notes", id, { body });
    },
    async deleteNote(id, reason) {
      await update("customer_notes", id, {
        deleted_at: new Date().toISOString(),
        delete_reason: reason,
      });
    },
    async addFlag(customerId, flagTypeId) {
      await insert("customer_flags", { customer_id: customerId, flag_type_id: flagTypeId });
    },
    async removeFlag(id, reason) {
      await update("customer_flags", id, {
        remove_reason: reason,
        removed_at: new Date().toISOString(),
      });
    },
    async startPhoto(customerId, file) {
      if (!requestKey) throw new CustomersError("Refresh the page and try again.", "22023");
      const ext = EXTENSIONS[file.type];
      if (!ext) throw new CustomersError("This file type cannot be added.", "22023");
      if (!(file.size > 0 && file.size <= MAX_PHOTO_BYTES))
        throw new CustomersError("A file can be at most 5 MB.", "22023");
      // A random name only: the original file name never reaches the stored path (B1).
      // The name comes from the one-time key, so a repeated request gets its first path.
      const path = `${tenantId}/customers/${customerId}/${await partKeyOf(requestKey, "file")}.${ext}`;
      const attachment = await insert<Attachment>("attachments", {
        customer_id: customerId,
        purpose: "customer_photo",
        storage_path: path,
        file_name: file.name.trim().slice(0, 200) || "file",
        mime_type: file.type,
        size_bytes: file.size,
      });
      const signed = await client.storage.from(BUCKET).createSignedUploadUrl(path);
      if (signed.error || !signed.data) {
        await update("attachments", attachment.id, {
          deleted_at: new Date().toISOString(),
          delete_reason: "Upload did not finish",
        });
        fail(signed.error ?? { message: "Upload could not start." });
      }
      return { attachment, uploadUrl: signed.data.signedUrl };
    },
    async abandonPhoto(id) {
      await update("attachments", id, {
        deleted_at: new Date().toISOString(),
        delete_reason: "Upload did not finish",
      });
    },
    async deletePhoto(id, reason) {
      await update("attachments", id, {
        deleted_at: new Date().toISOString(),
        delete_reason: reason,
      });
    },
    async photoUrl(attachmentId) {
      const a = ok(
        await client
          .from("attachments")
          .select("storage_path, erased_at, deleted_at")
          .eq("id", attachmentId)
          .maybeSingle(),
      ) as { storage_path: string; erased_at: string | null; deleted_at: string | null } | null;
      if (!a || a.erased_at) return null;
      const r = await client.storage
        .from(BUCKET)
        .createSignedUrl(a.storage_path, SIGNED_LINK_SECONDS);
      return r.data?.signedUrl ?? null;
    },
    async flagTypes() {
      return ok(
        await client.from("flag_types").select(FLAG_TYPE).order("sort_order"),
      ) as unknown as FlagType[];
    },
    async saveFlagType(input) {
      const { id, ...rest } = input;
      if (id) await update("flag_types", id, rest);
      else await insert("flag_types", rest);
    },
    async branches() {
      const rows = ok(await client.from("branches").select("id, name").order("name"));
      return rows as unknown as Array<{ id: string; name: string }>;
    },
    async changeMobile(id, newMobile, reason) {
      await saveRpc("change_customer_mobile", {
        p_customer_id: id,
        p_new_mobile: newMobile,
        p_reason: reason,
      });
    },
    async mergePreview(keepId, mergeId) {
      return rpc("merge_customers_preview", { p_keep_id: keepId, p_merge_id: mergeId });
    },
    async merge(keepId, mergeId, reason) {
      return saveRpc("merge_customers", {
        p_keep_id: keepId,
        p_merge_id: mergeId,
        p_reason: reason,
      });
    },
    async openWork(customerId) {
      return rpc("customer_open_work", { p_customer_id: customerId });
    },
    async anonymise(id, reason, confirm) {
      // The erase and the queue of files to delete are one database change. Then the files are
      // deleted right away; anything that fails stays queued, visible and retried (DL-053).
      await saveRpc("anonymise_customer", {
        p_customer_id: id,
        p_reason: reason,
        p_confirm: confirm,
      });
      // The details are already gone at this point, so a storage failure is not an error for the
      // person: the files stay on the list, the screen shows them as still being deleted (R5).
      await processFileRemovals(client, id).catch(() => undefined);
    },
    async fileRemovals(customerId) {
      const rows = await rpc<Array<FileRemoval & { storage_path?: string }>>("open_file_removals", {
        p_customer_id: customerId,
        p_limit: 200,
      });
      return rows.map((r) => omit(r, "storage_path"));
    },
    async retryFileRemovals(customerId) {
      return processFileRemovals(client, customerId);
    },
    async importRows(rows, dryRun, branchId) {
      const args = { p_rows: rows, p_dry_run: dryRun, p_branch_id: branchId };
      // A trial run saves nothing and needs no key.
      return dryRun ? rpc("import_customers", args) : saveRpc("import_customers", args);
    },
  };
}
