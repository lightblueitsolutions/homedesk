import { describe, expect, it } from "vitest";
import {
  csvCell,
  exportHeader,
  exportLine,
  filterParams,
  LOG_MODULES,
  parseActivityFilters,
  type ExportRow,
} from "./activity-model";

const ID = "d1c00000-0000-4000-8000-000000000006";
const BR = "d1b00000-0000-4000-8000-000000000001";

describe("activity log filters (standard 10.3)", () => {
  it("reads every filter from the address bar", () => {
    const f = parseActivityFilters({
      who: ID,
      type: "jobs",
      action: "jobs.job",
      from: "2026-12-01",
      to: "2026-12-11",
      branch: BR,
      module: "money",
      about: ID,
      before: "2026-12-11T10:00:00Z",
      beforeId: ID,
    });
    expect(f).toMatchObject({
      staffId: ID,
      recordType: "jobs",
      action: "jobs.job",
      branchId: BR,
      module: "money",
      aboutStaffId: ID,
      before: "2026-12-11T10:00:00Z",
    });
  });

  it("ignores malformed values", () => {
    const f = parseActivityFilters({
      who: "x",
      branch: "not-an-id",
      module: "Money; drop",
      from: "11/12/2026",
      type: "Jobs!",
      action: "=1+1",
      before: "soon",
    });
    expect(f).toEqual({
      staffId: null,
      recordType: null,
      recordId: null,
      action: null,
      from: null,
      to: null,
      branchId: null,
      module: null,
      aboutStaffId: null,
      before: null,
      beforeId: null,
    });
  });

  it("takes the first of repeated values", () => {
    expect(parseActivityFilters({ module: ["jobs", "money"] }).module).toBe("jobs");
  });

  it("keeps filters but not paging in links", () => {
    const f = parseActivityFilters({ module: "jobs", branch: BR, before: "2026-12-11T10:00:00Z" });
    expect(filterParams(f).toString()).toBe(`branch=${BR}&module=jobs`);
  });

  it("lists each area once", () => {
    expect(new Set(LOG_MODULES).size).toBe(LOG_MODULES.length);
  });
});

describe("activity log download", () => {
  it("guards spreadsheet formulas and quotes", () => {
    expect(csvCell("=SUM(A1)")).toBe("'=SUM(A1)");
    expect(csvCell("+91 98")).toBe("'+91 98");
    expect(csvCell("-5")).toBe("'-5");
    expect(csvCell("@x")).toBe("'@x");
    expect(csvCell('say "hi", ok')).toBe('"say ""hi"", ok"');
    expect(csvCell(null)).toBe("");
    expect(csvCell(12)).toBe("12");
  });

  it("has a header with every column", () => {
    expect(exportHeader().split(",")).toHaveLength(12);
  });

  const base: ExportRow = {
    created_at: "2026-12-11T10:00:00Z",
    created_by: ID,
    actor_kind: "staff",
    action: "jobs.job.updated",
    record_type: "jobs",
    record_id: ID,
    branch_id: BR,
    old_values: { stage: "new" },
    new_values: { stage: "done" },
    ip_address: "198.51.100.7",
    actor_display_name: "Asha (then)",
    user_agent: "Chrome on Windows",
  };
  const ctx = {
    when: () => "2026-12-11 15:30:00",
    nameOf: () => "Asha Now",
    branchOf: () => "Main",
  };

  it("uses the name kept on the row, else today's name", () => {
    expect(exportLine(base, ctx)).toContain("Asha (then)");
    expect(exportLine({ ...base, actor_display_name: null }, ctx)).toContain("Asha Now");
  });

  it("writes the place, changes, address and device", () => {
    const line = exportLine(base, ctx);
    expect(line).toContain("Main");
    expect(line).toContain("stage: new -> done");
    expect(line).toContain("198.51.100.7");
    expect(line).toContain("Chrome on Windows");
  });

  it("marks rows done through the AI assistant", () => {
    expect(exportLine({ ...base, via: "ai_connector" }, ctx)).toContain("AI assistant");
    expect(exportLine({ ...base, via: "ai_connector", ai_app: "Claude" }, ctx)).toContain(
      "AI assistant (Claude)",
    );
    expect(exportLine({ ...base, ai_app: "Claude" }, ctx)).not.toContain("AI assistant");
  });

  it("names automatic rows without a person", () => {
    const line = exportLine(
      { ...base, actor_kind: "system", created_by: null, actor_display_name: null },
      ctx,
    );
    expect(line).not.toContain("Asha");
  });
});
