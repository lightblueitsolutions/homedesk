import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

async function collect(gen: AsyncGenerator<string>) {
  const out: unknown[] = [];
  for await (const line of gen) out.push(JSON.parse(line));
  return out;
}

describe("companyExportLines", () => {
  it("writes a header, every row page by page, the file list and an end line", async () => {
    const { companyExportLines } = await import("./export");
    const calls: string[] = [];
    const db = {
      rpc: async (fn: string, args?: Record<string, unknown>) => {
        calls.push(fn);
        if (fn === "company_export_tables") return { data: ["customers", "jobs"], error: null };
        if (fn === "company_export_started") return { data: null, error: null };
        if (fn === "company_export_page") {
          const rows =
            args?.p_table === "customers" && args?.p_offset === 0
              ? Array.from({ length: 1000 }, (_, i) => ({ id: i }))
              : args?.p_table === "customers"
                ? [{ id: 1000 }]
                : [];
          return { data: { outcome: "ok", rows }, error: null };
        }
        if (fn === "company_export_files")
          return { data: [{ bucket: "b", path: "t/a.jpg", size: 10 }], error: null };
        return { data: null, error: null };
      },
    };
    const gen = await companyExportLines(db, {
      company: "Demo",
      createdAt: "2026-11-28T00:00:00Z",
    });
    const lines = (await collect(gen!)) as { type: string; table?: string }[];
    expect(lines[0]).toMatchObject({
      type: "export",
      company: "Demo",
      tables: ["customers", "jobs"],
    });
    expect(lines.filter((l) => l.type === "row" && l.table === "customers")).toHaveLength(1001);
    expect(lines.filter((l) => l.type === "row" && l.table === "jobs")).toHaveLength(0);
    expect(lines.at(-2)).toMatchObject({ type: "file", path: "t/a.jpg" });
    expect(lines.at(-1)).toEqual({ type: "end" });
    expect(calls.filter((c) => c === "company_export_started")).toHaveLength(1);
  });

  it("gives nothing when the database refuses the caller", async () => {
    const { companyExportLines } = await import("./export");
    const db = { rpc: async () => ({ data: null, error: { code: "42501" } }) };
    expect(await companyExportLines(db, { company: "x", createdAt: "x" })).toBeNull();
  });
});
