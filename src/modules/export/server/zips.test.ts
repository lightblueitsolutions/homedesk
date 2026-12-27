import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";
import { makeReportFile } from "@/modules/reports/server/make";
import { columnName, fileNames, listName } from "./names";

vi.mock("server-only", () => ({}));

const COLUMNS = [
  { c: "id", t: "id" },
  { c: "branch_id", t: "id" },
  { c: "branch_id:name", t: "text" },
  { c: "is_urgent", t: "bool" },
  { c: "amount", t: "number" },
  { c: "note", t: "text" },
];
const photo = (n: number, size = 5) => ["attachments", `t1/p${n}.jpg`, `Photos/P${n}.jpg`, size];
const START = {
  kind: "owner_full_download",
  id: "x1",
  tenant_id: "t1",
  company: "Demo Healthcare",
  words: { branch: "Clinic", customer: "Patient" },
  as_of: "2026-12-26 16:00:00",
  zone: "Asia/Kolkata",
  lists: [
    { no: 1, table: "jobs", columns: COLUMNS, count: 3, chunks: 2 },
    { no: 2, table: "tenant_settings", columns: [{ c: "id", t: "id" }], count: 0, chunks: 0 },
  ],
  files: { count: 3 },
  staff_photos: { count: 1 },
  missing: { count: 1 },
  position: { list: 1, chunk: 0 } as Record<string, number>,
  part: 1,
  part_bytes: 1_000_000,
};
const ROWS: Record<string, unknown[][]> = {
  "1/0": [
    ["o1", "b1", "Kochi", "true", "-5.00", "=1+1"],
    ["o2", null, null, "false", "7", 'say "hi", please'],
  ],
  "1/1": [["o3", "b1", "Kochi", null, null, null]],
  "-1/0": [photo(1), photo(2), photo(3)],
  "-2/0": [["Staff photos/Asha.jpg", Buffer.from("face").toString("base64")]],
  "-3/0": [["Photos/Lost.jpg"]],
};

/** The database and the two stores, as far as the maker uses them. */
function fake(over: Record<string, unknown> = {}) {
  let start = structuredClone({ ...START, ...(over.start as object) });
  const steps: Record<string, unknown>[] = [];
  const calls: string[] = [];
  const stored = new Map<string, Buffer>();
  const db = {
    rpc: async (name: string, args: Record<string, unknown>) => {
      calls.push(name);
      if (name === "report_file_start") return { data: start, error: null };
      if (name === "report_file_chunk")
        return { data: ROWS[`${args.p_section}/${args.p_chunk}`] ?? null, error: null };
      if (name === "report_file_fail") {
        steps.push({ fail: args.p_error });
        return { data: { status: "failed" }, error: null };
      }
      const a = args.p_args as { next?: Record<string, number> | null; part?: number };
      steps.push({ step: args.p_step, ...a });
      if (over.stepError) return { data: null, error: { hint: over.stepError } };
      if (args.p_step !== "part") return { data: { outcome: "ok" }, error: null };
      if (a.next) start = { ...start, position: a.next, part: a.part! + 1 };
      return { data: { outcome: a.next ? "more" : "ready" }, error: null };
    },
    storage: {
      from: (bucket: string) => ({
        upload: async (at: string, body: Blob) => {
          const most = over.storeMax as number | undefined;
          if (most && body.size > most)
            return { error: { message: "The object exceeded the maximum allowed size" } };
          stored.set(`${bucket}/${at}`, Buffer.from(await body.arrayBuffer()));
          return { error: null };
        },
        download: async (at: string) =>
          at === over.lost
            ? { data: null, error: { message: "Object not found" } }
            : { data: new Blob([(over.photo as Uint8Array<ArrayBuffer>) ?? "photo"]), error: null },
        remove: async () => ({ error: null }),
      }),
    },
  };
  return { db: db as never, steps, stored, calls };
}

/** Opened by a program that is not ours. */
function unzip(bytes: Buffer): Record<string, string> {
  const dir = mkdtempSync(path.join(tmpdir(), "zip-test-"));
  try {
    writeFileSync(path.join(dir, "a.zip"), bytes);
    execFileSync("unzip", ["-q", path.join(dir, "a.zip"), "-d", path.join(dir, "out")]);
    const names = execFileSync("unzip", ["-Z1", path.join(dir, "a.zip")], { encoding: "utf8" })
      .trim()
      .split("\n");
    return Object.fromEntries(
      names.map((n) => [n, readFileSync(path.join(dir, "out", n), "utf8")]),
    );
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

describe("the names in the download", () => {
  it("are words, with the company's own for a location and a customer", () => {
    const own = {
      branch: "Clinic",
      branches: "Clinics",
      customer: "Patient",
      customers: "Patients",
    };
    expect(
      ["jobs", "branches", "customers", "job_stage_history"].map((n) => listName(n, own)),
    ).toEqual(["Orders", "Clinics", "Patients", "Order stage history"]);
    expect(
      ["customer_id:name", "is_vip", "pin_code", "created_by"].map((n) => columnName(n, own)),
    ).toEqual(["Patient", "VIP", "PIN code", "Created by"]);
    expect(columnName("created_by", own, true)).toBe("Created by ID");
    expect(columnName("branch_id", own, true)).toBe("Clinic ID");
    expect(listName("branches")).toBe("Locations");
  });
});

describe("the file names of the lists", () => {
  const names = (own: Record<string, string>, ...tables: string[]) => [
    ...fileNames(tables, own).values(),
  ];
  it("hold nothing a computer cannot store or that leads to another folder", () => {
    expect(names({ branches: "A/B", customers: "../../up" }, "branches", "customers")).toEqual([
      "A B",
      "up",
    ]);
    expect(
      names({ branches: 'C:\\"x"<y>|?*\u0007', customers: "///" }, "branches", "customers"),
    ).toEqual(["C x y", "Customers"]);
  });
  it("are each used once, also when the company's word is the name of another list", () => {
    expect(
      names({ branches: "Vehicles", customers: "vehicles" }, "branches", "customers", "vehicles"),
    ).toEqual(["Vehicles", "Vehicles (2)", "Vehicles (3)"]);
  });
});

describe("the full company download", () => {
  it("puts lists with the same word in files of their own, as the counts say", async () => {
    const lists = [
      { no: 1, table: "branches", columns: [{ c: "id", t: "id" }], count: 0, chunks: 0 },
      { no: 2, table: "customers", columns: [{ c: "id", t: "id" }], count: 0, chunks: 0 },
    ];
    const x = fake({
      start: {
        lists,
        words: { branches: "../Places", customers: "Places" },
        files: { count: 0 },
        staff_photos: { count: 0 },
        missing: { count: 0 },
      },
    });
    expect(await makeReportFile(x.db, "x1")).toBe("ready");
    const files = unzip(x.stored.get("report-files/t1/x1-1.zip")!);
    expect(Object.keys(files)).toEqual(["Counts.csv", "Lists/Places.csv", "Lists/Places (2).csv"]);
    expect(files["Counts.csv"]).toContain("../Places,Lists/Places.csv,0\r\n");
    expect(files["Counts.csv"]).toContain("Places,Lists/Places (2).csv,0\r\n");
  });
  it("puts every list, photo and count in one zip when it fits", async () => {
    const x = fake();
    expect(await makeReportFile(x.db, "x1")).toBe("ready");
    const files = unzip(x.stored.get("report-files/t1/x1-1.zip")!);
    expect(Object.keys(files)).toEqual([
      "Counts.csv",
      "Photos not found.csv",
      "Lists/Orders.csv",
      "Lists/Company settings.csv",
      "Photos/P1.jpg",
      "Photos/P2.jpg",
      "Photos/P3.jpg",
      "Staff photos/Asha.jpg",
    ]);
    // Readable heads in the company's words, words for yes and no, and typed text that stays text.
    expect(files["Lists/Orders.csv"]).toBe(
      "\uFEFFID,Clinic ID,Clinic,Urgent,Amount,Note\r\n" +
        "o1,b1,Kochi,Yes,-5.00,'=1+1\r\n" +
        'o2,,,No,7,"say ""hi"", please"\r\n' +
        "o3,b1,Kochi,,,\r\n",
    );
    expect(files["Counts.csv"]).toContain("Orders,Lists/Orders.csv,3\r\n");
    expect(files["Counts.csv"]).toContain("Company settings,Lists/Company settings.csv,0\r\n");
    expect(files["Counts.csv"]).toContain("Photos and documents,,3\r\n");
    expect(files["Counts.csv"]).toContain("2026-12-26 16:00:00");
    expect(files["Photos not found.csv"]).toContain("Photos/Lost.jpg");
    expect(files["Photos/P2.jpg"]).toBe("photo");
    expect(files["Staff photos/Asha.jpg"]).toBe("face");
    expect(x.steps).toEqual([
      {
        step: "part",
        part: 1,
        path: "t1/x1-1.zip",
        bytes: x.stored.get("report-files/t1/x1-1.zip")!.length,
        rows: 3,
        files: 4,
        next: null,
      },
    ]);
  });

  it("goes on in the next zip when one is full, also inside a list, and loses nothing", async () => {
    // So small that every piece fills a zip.
    const x = fake({ start: { part_bytes: 10 } });
    expect(await makeReportFile(x.db, "x1")).toBe("ready");
    const parts = [...x.stored.values()].map(unzip);
    const all = parts.flatMap((p) => Object.keys(p));
    expect(new Set(all).size).toBe(all.length);
    expect(all).toContain("Lists/Orders.csv");
    expect(all).toContain("Lists/Orders from row 1001.csv");
    const lines = parts.flatMap((p) =>
      Object.entries(p)
        .filter(([n]) => n.startsWith("Lists/Orders"))
        .flatMap(([, text]) => text.trim().split("\r\n").slice(1)),
    );
    expect(lines.map((l) => l.slice(0, 2))).toEqual(["o1", "o2", "o3"]);
    expect(all.filter((n) => n.startsWith("Photos/"))).toHaveLength(3);
    const done = x.steps.filter((s) => s.step === "part");
    expect(done.map((s) => s.part)).toEqual(done.map((_, i) => i + 1));
    expect(done.reduce((n, s) => n + (s.rows as number), 0)).toBe(3);
    expect(done.reduce((n, s) => n + (s.files as number), 0)).toBe(4);
    expect(done.at(-1)!.next).toBeNull();
  });

  it("starts where the last run stopped", async () => {
    const x = fake({ start: { position: { file: 2 }, part: 5 } });
    expect(await makeReportFile(x.db, "x1")).toBe("ready");
    expect(Object.keys(unzip(x.stored.get("report-files/t1/x1-5.zip")!))).toEqual([
      "Photos/P3.jpg",
      "Staff photos/Asha.jpg",
    ]);
    expect(x.steps[0]).toMatchObject({ part: 5, rows: 0, files: 2 });
  });

  it("stops in time and leaves the rest to the next run", async () => {
    const x = fake({ start: { part_bytes: 10 } });
    expect(await makeReportFile(x.db, "x1", Date.now() - 1)).toBe("busy");
    expect(x.steps.map((s) => s.step)).toEqual(["part", "pause"]);
  });

  it("makes smaller zips when the store takes no large ones", async () => {
    const x = fake({
      storeMax: 60_000_000,
      photo: new Uint8Array(30_000_000),
      start: {
        part_bytes: 180_000_000,
        files: { count: 3 },
      },
    });
    ROWS["-1/0"] = [photo(1, 30_000_000), photo(2, 30_000_000), photo(3, 30_000_000)];
    try {
      expect(await makeReportFile(x.db, "x1")).toBe("ready");
    } finally {
      ROWS["-1/0"] = [photo(1), photo(2), photo(3)];
    }
    expect(x.steps.map((s) => s.step)).toEqual(["smaller", "part", "part", "part"]);
    expect(Math.max(...[...x.stored.values()].map((b) => b.length))).toBeLessThan(50_000_000);
  }, 20_000);

  it("fails as a whole when one photo cannot be read", async () => {
    const x = fake({ lost: "t1/p2.jpg" });
    expect(await makeReportFile(x.db, "x1")).toBe("failed");
    expect(x.steps).toEqual([{ fail: "photo_missing" }]);
    expect(x.stored.size).toBe(0);
  });

  it("fails when a photo comes only in part", async () => {
    const x = fake({ photo: new TextEncoder().encode("pho") });
    expect(await makeReportFile(x.db, "x1")).toBe("failed");
    expect(x.steps).toEqual([{ fail: "photo_missing" }]);
  });

  it("fails when rows are missing from the copy", async () => {
    const x = fake({
      start: { lists: [{ no: 9, table: "jobs", columns: COLUMNS, count: 1, chunks: 1 }] },
    });
    expect(await makeReportFile(x.db, "x1")).toBe("failed");
    expect(x.steps).toEqual([{ fail: "rows_missing" }]);
  });

  it("fails when the last check of the database refuses it", async () => {
    const x = fake({ stepError: "rows_missing" });
    expect(await makeReportFile(x.db, "x1")).toBe("failed");
    expect(x.steps.at(-1)).toEqual({ fail: "rows_missing" });
  });
});
