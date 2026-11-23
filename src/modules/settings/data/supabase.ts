import type { HasId, Row, SettingsRepository, SettingsTable } from "./repository";

/**
 * The smallest part of the Supabase browser client this module uses. The real client (created by
 * the access module with the signed-in session) satisfies it, so this file needs no extra package.
 */
export interface SupabaseLike {
  from(table: string): {
    select(columns?: string): FilterBuilder;
    insert(row: Record<string, unknown>): { select(): { single(): PromiseLike<Result<Row>> } };
    update(patch: Record<string, unknown>): {
      eq(col: string, value: string): { select(): { single(): PromiseLike<Result<Row>> } };
      neq(col: string, value: unknown): PromiseLike<{ error: { message: string } | null }>;
    };
  };
  rpc(
    name: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ error: { message: string } | null }>;
}
interface Result<T> {
  data: T | null;
  error: { message: string } | null;
}
interface FilterBuilder extends PromiseLike<Result<Row[]>> {
  eq(col: string, value: string): FilterBuilder;
  order(col: string): FilterBuilder;
}

function ok<T>(r: Result<T>): T {
  if (r.error || r.data === null) throw new Error(r.error?.message ?? "No data returned.");
  return r.data;
}

/** Runs every call as the signed-in user: the database's permission rules are the real check. */
export function createSupabaseSettingsRepository(client: SupabaseLike): SettingsRepository {
  return {
    async list<R extends HasId>(table: SettingsTable, filter: Record<string, string> = {}) {
      let q = client.from(table).select("*");
      for (const [k, v] of Object.entries(filter)) q = q.eq(k, v);
      return ok(await q.order("created_at")) as R[];
    },
    async insert<R extends HasId>(table: SettingsTable, row: Record<string, unknown>) {
      return ok(await client.from(table).insert(row).select().single()) as R;
    },
    async update<R extends HasId>(
      table: SettingsTable,
      id: string,
      patch: Record<string, unknown>,
    ) {
      return ok(await client.from(table).update(patch).eq("id", id).select().single()) as R;
    },
    async reorderStages(workspaceId, stageIds) {
      const { error } = await client.rpc("reorder_workspace_stages", {
        p_workspace_id: workspaceId,
        p_stage_ids: stageIds,
      });
      if (error) throw new Error(error.message);
    },
    async setPaymentDefaultAll(isAdvance) {
      // One statement; row security keeps it to the signed-in company.
      const { error } = await client
        .from("workspaces")
        .update({ is_advance_payment_default: isAdvance })
        .neq("is_advance_payment_default", isAdvance);
      if (error) throw new Error(error.message);
    },
  };
}
