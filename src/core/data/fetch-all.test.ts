import { describe, expect, it } from "vitest";
import { fetchAllRows } from "./fetch-all";

const source = Array.from({ length: 2345 }, (_, i) => i);
const pager = (from: number, to: number) =>
  Promise.resolve({ data: source.slice(from, to + 1), error: null });

describe("fetchAllRows (audit PERF-01)", () => {
  it("reads every row across pages", async () => {
    const r = await fetchAllRows(pager);
    expect(r.rows).toHaveLength(2345);
    expect(r.rows.at(-1)).toBe(2344);
    expect(r.tooMany).toBe(false);
  });

  it("says so instead of cutting quietly past the ceiling", async () => {
    const r = await fetchAllRows(pager, { pageSize: 500, max: 1000 });
    expect(r.rows).toEqual([]);
    expect(r.error).toBeInstanceOf(Error);
    expect(r.tooMany).toBe(true);
  });

  it("stops on an error and passes it on", async () => {
    const r = await fetchAllRows(() => Promise.resolve({ data: null, error: new Error("x") }));
    expect(r.error).toBeInstanceOf(Error);
    expect(r.rows).toEqual([]);
  });

  it("returns no rows when a later page fails, never half a list", async () => {
    const r = await fetchAllRows(
      (from, to) =>
        from === 0
          ? Promise.resolve({ data: source.slice(from, to + 1), error: null })
          : Promise.resolve({ data: null, error: new Error("page 2") }),
      { pageSize: 1000 },
    );
    expect(r.rows).toEqual([]);
    expect(r.error).toBeInstanceOf(Error);
  });
});
