import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { handleSettings, settingsTables, type Db } from "@/modules/settings/server/handler";
import {
  createSupabaseCustomersRepository,
  type SupabaseLike,
} from "@/modules/customers/data/supabase";

// A page asks for the columns it shows, never for the whole row (standard 13.3): a column added
// later, or one the screen has no use for, does not travel to the browser by itself (DL-5863).

const files = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((f) =>
    f.isDirectory() ? files(join(dir, f.name)) : [join(dir, f.name)],
  );

/** Remembers what was asked of each table and answers one row. */
function spy() {
  const asked: Record<string, string | undefined> = {};
  const query: Record<string, unknown> = {
    then: (f: (v: unknown) => unknown) => Promise.resolve({ data: [], error: null }).then(f),
    maybeSingle: async () => ({ data: { id: "c" }, error: null }),
  };
  for (const m of ["eq", "is", "order"]) query[m] = () => query;
  const from = (table: string) => ({
    select: (columns?: string) => ((asked[table] = columns), query),
  });
  return { asked, client: { from } };
}
const whole = (columns: string | undefined) => !columns || /\*/.test(columns);

describe("named columns", () => {
  it("no page or route asks for a whole row", () => {
    const found = files("src")
      .filter((f) => /\.tsx?$/.test(f) && !/\.test\.tsx?$/.test(f))
      .filter((f) => /\.select\(\s*(["'`]\s*\*|\))/.test(readFileSync(f, "utf8")))
      // The box of a code is selected as text, not read from a table.
      .filter((f) => !f.endsWith("access/ui/OtpCard.tsx"));
    expect(found).toEqual([]);
  });

  it("every settings list names its columns, and leaves out who the row belongs to", async () => {
    const { asked, client } = spy();
    const owner = { tenantId: "t", isOwner: true, permissions: {} };
    for (const table of settingsTables)
      await handleSettings(owner, client as unknown as Db, { op: "list", table });
    for (const table of settingsTables) {
      expect(whole(asked[table]), table).toBe(false);
      expect(asked[table]!.split(", "), table).toContain("id");
      expect(asked[table], table).not.toMatch(/tenant_id|created_by/);
    }
    expect(asked.workspace_upload_rules).toMatch(/workspace_id.*order_kind/);
  });

  it("so does the customer page", async () => {
    const { asked, client } = spy();
    const repo = createSupabaseCustomersRepository(client as unknown as SupabaseLike, "t");
    await repo.get("c");
    await repo.flagTypes();
    expect(Object.keys(asked).sort()).toEqual([
      "attachments",
      "customer_addresses",
      "customer_flags",
      "customer_notes",
      "customers",
      "flag_types",
    ]);
    for (const [table, columns] of Object.entries(asked)) {
      expect(whole(columns), table).toBe(false);
      expect(columns, table).not.toMatch(/tenant_id|deleted_by|delete_reason|anonymised_by/);
    }
  });
});
