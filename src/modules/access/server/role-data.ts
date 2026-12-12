import "server-only";
import { userClient } from "@/core/auth/supabase";

// Reads for the role grid (standard 6.3). Run as the signed-in person; the screens are Owner-only
// and row level security limits both reads to the person's own company.

export interface RoleExtras {
  description: string | null;
  /** When the role was last saved (created, if never saved since): "New" badges compare to it. */
  savedAt: string | null;
}

/** Description and last-saved time of each role of the company, by role id. */
export async function loadRoleExtras(): Promise<Map<string, RoleExtras>> {
  const db = await userClient();
  const { data } = await db.from("roles").select("id, description, created_at, updated_at");
  const rows = (data ?? []) as Array<{
    id: string;
    description: string | null;
    created_at: string | null;
    updated_at: string | null;
  }>;
  return new Map(
    rows.map((r) => [
      r.id,
      { description: r.description ?? null, savedAt: r.updated_at ?? r.created_at ?? null },
    ]),
  );
}

/** When each right was added to HomeDesk, by key. */
export async function loadKeyAddedAt(): Promise<Record<string, string>> {
  const db = await userClient();
  const { data } = await db.from("permission_keys").select("key, created_at");
  return Object.fromEntries(
    ((data ?? []) as Array<{ key: string; created_at: string }>).map((k) => [k.key, k.created_at]),
  );
}
