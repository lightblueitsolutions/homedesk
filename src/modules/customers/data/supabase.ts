import type { CustomersRepository } from "./repository";
import {
  CustomersError,
  type Address,
  type Attachment,
  type CustomerDetail,
  type CustomerListRow,
  type FlagType,
  type Note,
} from "../types";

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

export function createSupabaseCustomersRepository(
  client: SupabaseLike,
  tenantId: string,
): CustomersRepository {
  const rpc = async <T>(name: string, args: Record<string, unknown>) =>
    ok(await client.rpc(name, args)) as T;
  const update = async (table: string, id: string, patch: Record<string, unknown>) => {
    ok(await client.from(table).update(patch).eq("id", id));
  };
  const insert = async <T>(table: string, row: Record<string, unknown>) =>
    ok(
      await client
        .from(table)
        .insert({ tenant_id: tenantId, ...row })
        .select()
        .single(),
    ) as T;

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
    async byMobile(mobile) {
      return rpc("customer_by_mobile", { p_mobile: mobile });
    },
    async get(id) {
      const customer = ok(await client.from("customers").select("*").eq("id", id).maybeSingle());
      if (!customer) return null;
      const [addresses, notes, flags, attachments] = await Promise.all([
        client.from("customer_addresses").select("*").eq("customer_id", id).order("created_at"),
        client
          .from("customer_notes")
          .select("*")
          .eq("customer_id", id)
          .order("created_at", { ascending: false }),
        client.from("customer_flags").select("*").eq("customer_id", id).order("created_at"),
        client
          .from("attachments")
          .select("*")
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
      const rows = await rpc<Array<{ customer_id: string; is_existing: boolean }>>(
        "create_customer",
        {
          p_mobile: input.mobile,
          p_name: input.name,
          p_source: input.source,
          p_preferred_branch_id: input.preferred_branch_id ?? null,
          p_alternate_phone: input.alternate_phone ?? null,
          p_gender: input.gender ?? "not_given",
          p_date_of_birth: input.date_of_birth ?? null,
          p_address: input.address ?? null,
        },
      );
      const r = rows[0]!;
      return { id: r.customer_id, isExisting: r.is_existing };
    },
    async update(id, patch) {
      await update("customers", id, patch);
    },
    async addAddress(customerId, input) {
      return insert<Address>("customer_addresses", { customer_id: customerId, ...input });
    },
    async updateAddress(id, patch) {
      await update("customer_addresses", id, patch);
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
      ok(
        await client
          .from("customer_flags")
          .insert({ tenant_id: tenantId, customer_id: customerId, flag_type_id: flagTypeId }),
      );
    },
    async removeFlag(id, reason) {
      await update("customer_flags", id, {
        remove_reason: reason,
        removed_at: new Date().toISOString(),
      });
    },
    async addPhoto(customerId, file) {
      const safe = file.name.replace(/[^A-Za-z0-9._-]+/g, "-").slice(-80) || "file";
      const path = `${tenantId}/customers/${customerId}/${crypto.randomUUID()}-${safe}`;
      ok(
        await client.storage
          .from(BUCKET)
          .upload(path, file, { contentType: file.type, upsert: false }),
      );
      return insert<Attachment>("attachments", {
        customer_id: customerId,
        purpose: "customer_photo",
        storage_path: path,
        file_name: file.name.slice(0, 200),
        mime_type: file.type,
        size_bytes: file.size,
      });
    },
    async deletePhoto(id, reason) {
      await update("attachments", id, {
        deleted_at: new Date().toISOString(),
        delete_reason: reason,
      });
    },
    async photoUrl(a) {
      if (a.erased_at) return null;
      const r = await client.storage
        .from(BUCKET)
        .createSignedUrl(a.storage_path, SIGNED_LINK_SECONDS);
      return r.data?.signedUrl ?? null;
    },
    async flagTypes() {
      return ok(
        await client.from("flag_types").select("*").order("sort_order"),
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
      await rpc("change_customer_mobile", {
        p_customer_id: id,
        p_new_mobile: newMobile,
        p_reason: reason,
      });
    },
    async mergePreview(keepId, mergeId) {
      return rpc("merge_customers_preview", { p_keep_id: keepId, p_merge_id: mergeId });
    },
    async merge(keepId, mergeId, reason) {
      return rpc("merge_customers", { p_keep_id: keepId, p_merge_id: mergeId, p_reason: reason });
    },
    async anonymise(id, reason, confirm) {
      const r = await rpc<{ storage_paths: string[] }>("anonymise_customer", {
        p_customer_id: id,
        p_reason: reason,
        p_confirm: confirm,
      });
      // The records are already erased; now remove the files themselves from the bucket.
      if (r.storage_paths.length) ok(await client.storage.from(BUCKET).remove(r.storage_paths));
    },
    async importRows(rows, dryRun) {
      return rpc("import_customers", { p_rows: rows, p_dry_run: dryRun });
    },
  };
}
