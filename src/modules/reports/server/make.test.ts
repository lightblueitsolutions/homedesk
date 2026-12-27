import { describe, expect, it, vi } from "vitest";
import { makeReportFile, runReportFiles } from "./make";

vi.mock("server-only", () => ({}));

const START = {
  id: "f1",
  tenant_id: "t1",
  key: "collections",
  format: "csv",
  as_of: "2026-12-24T06:00:00Z",
  own_name: null,
  company: "Demo Healthcare",
  asked_by: "Asha",
  date_kind: "range",
  settings: {
    currency_code: "INR",
    time_zone: "Asia/Kolkata",
    date_format: "DD/MM/YYYY",
    time_format: "24h",
    number_format: "comma_dot",
    country_code: "IN",
  },
  filters: { from: "2026-12-01", to: "2026-12-24" },
  sections: [
    {
      columns: [
        { key: "mode", type: "name" },
        { key: "net", type: "money" },
      ],
      totals: { net: 3 },
      count: 2,
      chunks: 1,
    },
  ],
};
type Call = [string, Record<string, unknown>];

/** The database and the file store, as far as the maker uses them. */
function fake(over: Partial<Record<string, unknown>> = {}) {
  const calls: Call[] = [];
  const stored = new Map<string, { text: string; type?: string }>();
  const answers: Record<string, unknown> = {
    report_file_start: START,
    report_file_chunk: [
      ["Cash", 1],
      ["UPI", 2],
    ],
    report_file_done: { ok: true },
    report_file_fail: { error: "x", status: "failed" },
    ...over,
  };
  const db = {
    rpc: async (name: string, args: Record<string, unknown>) => {
      calls.push([name, args]);
      const a = answers[name];
      return a instanceof Error
        ? { data: null, error: { message: a.message, hint: a.message } }
        : { data: a, error: null };
    },
    storage: {
      from: (bucket: string) => ({
        upload: async (path: string, body: Blob, o: { contentType: string }) => {
          if (over.upload) return { error: { message: "no room" } };
          stored.set(`${bucket}/${path}`, { text: await body.text(), type: o.contentType });
          return { error: null };
        },
        remove: async (paths: string[]) => {
          calls.push(["remove", { paths }]);
          return { error: over.remove ? { message: "x" } : null };
        },
      }),
    },
  };
  return { db: db as never, calls, stored, names: () => calls.map((c) => c[0]) };
}

describe("making a file", () => {
  it("writes it, stores it in the company's own folder and reports the rows it wrote", async () => {
    const x = fake();
    expect(await makeReportFile(x.db, "f1")).toBe("ready");
    const file = x.stored.get("report-files/t1/f1.csv")!;
    expect(file.type).toBe("text/csv");
    expect(file.text).toContain("Demo Healthcare\r\nCollections\r\n01/12/2026 to 24/12/2026");
    expect(file.text).toContain("Cash,1.00\r\nUPI,2.00\r\nTotal,3.00\r\n2 rows");
    expect(x.calls.at(-1)).toEqual([
      "report_file_done",
      { p_id: "f1", p_rows: 2, p_path: "t1/f1.csv" },
    ]);
  });
  it("leaves a file alone that another run is making", async () => {
    const x = fake({ report_file_start: { error: "busy" } });
    expect(await makeReportFile(x.db, "f1")).toBe("busy");
    expect(x.names()).toEqual(["report_file_start"]);
  });
  it("stops when the database refuses it, without a file", async () => {
    const x = fake({ report_file_start: { error: "not_allowed" } });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.stored.size).toBe(0);
  });
  it("marks it failed when a piece is missing, and stores nothing", async () => {
    const x = fake({ report_file_chunk: null });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.stored.size).toBe(0);
    expect(x.calls).toContainEqual(["report_file_fail", { p_id: "f1", p_error: "rows_missing" }]);
  });
  it("marks it failed when the store does not take it", async () => {
    const x = fake({ upload: true });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.calls).toContainEqual(["report_file_fail", { p_id: "f1", p_error: "not_stored" }]);
    // The store may have taken it and only its answer was lost.
    expect(x.calls.at(-1)).toEqual(["remove", { paths: ["t1/f1.csv"] }]);
  });
  it("keeps the file when it was ready after all and only the answer was lost", async () => {
    const x = fake({
      report_file_done: new Error("no_answer"),
      report_file_fail: { error: "no_answer", status: "ready" },
    });
    expect(await makeReportFile(x.db, "f1")).toBe("ready");
    expect(x.names()).not.toContain("remove");
  });
  it("leaves the file to the clean-up when the database does not say how it stands", async () => {
    const x = fake({ report_file_done: new Error("gone"), report_file_fail: new Error("gone") });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.names()).not.toContain("remove");
  });
  it("takes the file out of the store again when the last check refuses it", async () => {
    const x = fake({ report_file_done: new Error("rows_missing") });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.calls.slice(-2)).toEqual([
      ["report_file_fail", { p_id: "f1", p_error: "rows_missing" }],
      ["remove", { paths: ["t1/f1.csv"] }],
    ]);
  });
  it("also when the asker signed out while it was made", async () => {
    const x = fake({ report_file_done: { error: "signed_out" } });
    expect(await makeReportFile(x.db, "f1")).toBe("failed");
    expect(x.names()).toContain("remove");
  });
});

describe("the scheduled run", () => {
  it("makes what waits and removes what has ended", async () => {
    const x = fake({
      report_files_due: { make: ["f1"], remove: [{ id: "old", paths: ["t1/old.pdf"] }] },
      report_file_removed: { ok: true },
    });
    expect(await runReportFiles(x.db)).toEqual({ made: 1, removed: 1 });
    expect(x.names().slice(0, 3)).toEqual(["report_files_due", "remove", "report_file_removed"]);
  });
  it("keeps an ended file listed when it could not be removed", async () => {
    const x = fake({
      report_files_due: { make: [], remove: [{ id: "old", paths: ["t1/old.pdf"] }] },
      remove: true,
    });
    expect(await runReportFiles(x.db)).toEqual({ made: 0, removed: 0 });
    expect(x.names()).not.toContain("report_file_removed");
  });
  it("takes out stored files that belong to no ready file", async () => {
    const x = fake({
      report_files_due: { make: [], remove: [], sweep: ["t1/lost.pdf", "t2/lost.csv"] },
    });
    expect(await runReportFiles(x.db)).toEqual({ made: 0, removed: 2 });
    expect(x.calls).toContainEqual(["remove", { paths: ["t1/lost.pdf", "t2/lost.csv"] }]);
  });
  it("does not start another long file when the run is nearly over", async () => {
    const x = fake({ report_files_due: { make: ["f1", "f2"], remove: [] } });
    expect(await runReportFiles(x.db, Date.now() - 1)).toEqual({ made: 0, removed: 0 });
  });
});
