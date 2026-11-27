import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

describe("processCompanyFileRemovals", () => {
  it("removes queued files per bucket and marks each batch", async () => {
    const { processCompanyFileRemovals } = await import("./storage-removals");
    const calls: [string, Record<string, unknown>][] = [];
    const removedPaths: string[][] = [];
    const db = {
      rpc: async (fn: string, args: Record<string, unknown>) => {
        calls.push([fn, args]);
        if (fn === "platform_storage_removals_due")
          return {
            data: [
              { id: "1", bucket: "attachments", path: "t/a.jpg" },
              { id: "2", bucket: "attachments", path: "t/b.jpg" },
              { id: "3", bucket: "uploads", path: "t/c.pdf" },
            ],
            error: null,
          };
        return { data: null, error: null };
      },
      storage: {
        from: (bucket: string) => ({
          remove: async (paths: string[]) => {
            removedPaths.push(paths);
            return { error: bucket === "uploads" ? { message: "down" } : null };
          },
        }),
      },
    };
    expect(await processCompanyFileRemovals(db)).toEqual({ removed: 2, failed: 1 });
    expect(removedPaths).toEqual([["t/a.jpg", "t/b.jpg"], ["t/c.pdf"]]);
    expect(calls.filter((c) => c[0] === "platform_storage_removal_done")).toEqual([
      ["platform_storage_removal_done", { p_ids: ["1", "2"], p_error: null }],
      ["platform_storage_removal_done", { p_ids: ["3"], p_error: "down" }],
    ]);
  });
});
