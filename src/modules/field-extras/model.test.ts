import { describe, expect, it } from "vitest";
import {
  BATCH_MAX_JOBS,
  distanceKm,
  fieldExtrasErrorKeys,
  normPin,
  parsePins,
  pinState,
  suggestBatches,
  type BatchJob,
} from "./model";

const job = (n: number, over: Partial<BatchJob> = {}): BatchJob => ({
  id: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`,
  jobNumber: `LS-${String(n).padStart(6, "0")}`,
  workspaceName: "Lab",
  address: null,
  pinCode: "682001",
  latitude: null,
  longitude: null,
  requestedWindow: null,
  laterDay: null,
  ...over,
});

// About 0.011 degrees of latitude is 1.2 km.
const at = (lat: number, lon = 76.28) => ({ latitude: lat, longitude: lon });

describe("pin codes", () => {
  it("compares without spaces, dashes or case", () => {
    expect(normPin(" 682 001 ")).toBe("682001");
    expect(normPin("ab-12 cd")).toBe("AB12CD");
    expect(normPin("   ")).toBeNull();
    expect(normPin(42)).toBeNull();
  });

  it("reads a typed or pasted list, keeping first-seen order and dropping repeats", () => {
    expect(parsePins("682001, 682002;682003\n682001\n682 004").pins).toEqual([
      "682001",
      "682002",
      "682003",
      "682004",
    ]);
  });

  it("reads a CSV file's cells and reports what is not a pin code", () => {
    const r = parsePins('"682001",x\n"682002",??\n,\n');
    expect(r.pins).toEqual(["682001", "682002"]);
    expect(r.bad).toEqual(["x", "??"]);
  });

  it("answers served, outside, no list and no pin like the database", () => {
    expect(pinState([], "682001")).toBe("no_list");
    expect(pinState(["682001"], "")).toBe("no_pin");
    expect(pinState(["682001"], "682 001")).toBe("served");
    expect(pinState(["682001"], "682999")).toBe("outside");
  });
});

describe("route batching", () => {
  it("measures straight-line distance", () => {
    expect(distanceKm(at(10), at(10))).toBe(0);
    expect(distanceKm(at(10), at(10.0449))).toBeGreaterThan(4.9);
    expect(distanceKm(at(10), at(10.0449))).toBeLessThan(5.1);
  });

  it("puts jobs within 3 km together and keeps a far one apart", () => {
    const batches = suggestBatches([
      job(1, at(10)),
      job(2, at(10.011)),
      job(3, at(10.1)),
      job(4, at(10.02)),
    ]);
    expect(batches.map((b) => b.jobs.map((j) => j.jobNumber))).toEqual([
      ["LS-000001", "LS-000002", "LS-000004"],
      ["LS-000003"],
    ]);
    expect(batches[0]!.spreadKm).toBeGreaterThan(2);
    expect(batches[0]!.spreadKm).toBeLessThanOrEqual(3);
  });

  it("never stretches a batch wider than the radius", () => {
    // 1 and 2 are 2.2 km apart, 2 and 3 are 2.2 km apart, but 1 and 3 are 4.4 km apart.
    const batches = suggestBatches([job(1, at(10)), job(2, at(10.02)), job(3, at(10.04))]);
    expect(batches).toHaveLength(2);
    expect(batches[0]!.jobs.map((j) => j.id)).toEqual([job(1).id, job(2).id]);
  });

  it("never mixes orders of different days (DL-5950)", () => {
    const batches = suggestBatches([
      job(1, at(10)),
      job(2, at(10)),
      job(3, { ...at(10), laterDay: "2026-12-30" }),
      job(4, { ...at(10), laterDay: "2026-12-31" }),
      job(5, { ...at(10), laterDay: "2026-12-30" }),
    ]);
    expect(batches.map((b) => [b.laterDay, b.jobs.length])).toEqual([
      [null, 2],
      ["2026-12-30", 2],
      ["2026-12-31", 1],
    ]);
  });

  it("groups a job with no location by pin code, and keeps different pin codes apart", () => {
    const batches = suggestBatches([
      job(1),
      job(2, { pinCode: "682 001" }),
      job(3, { pinCode: "682002" }),
    ]);
    expect(batches.map((b) => b.jobs.length)).toEqual([2, 1]);
    expect(batches[0]!.isUnlocated).toBe(true);
    expect(batches[0]!.spreadKm).toBeNull();
  });

  it("lets a located job join an unlocated one only through the pin code", () => {
    const batches = suggestBatches([job(1), job(2, { ...at(10), pinCode: "682001" })]);
    expect(batches).toHaveLength(1);
    expect(suggestBatches([job(1), job(2, { ...at(10), pinCode: "682002" })])).toHaveLength(2);
  });

  it("leaves a job with neither a location nor a pin code on its own", () => {
    const batches = suggestBatches([job(1, { pinCode: null }), job(2, { pinCode: null })]);
    expect(batches).toHaveLength(2);
  });

  it("fills a batch to its limit and starts the next", () => {
    const many = Array.from({ length: BATCH_MAX_JOBS + 2 }, (_, i) => job(i + 1, at(10)));
    const batches = suggestBatches(many);
    expect(batches.map((b) => b.jobs.length)).toEqual([BATCH_MAX_JOBS, 2]);
  });

  it("starts oldest first and changes nothing about its input", () => {
    const input = [job(1, at(10)), job(2, at(10.001))];
    const copy = JSON.stringify(input);
    suggestBatches(input);
    expect(JSON.stringify(input)).toBe(copy);
    expect(suggestBatches([])).toEqual([]);
  });
});

describe("errors", () => {
  it("turns the database's rule key into a language key", () => {
    expect(fieldExtrasErrorKeys({ hint: "checklist_needed" })).toEqual(["checklist_needed"]);
    expect(fieldExtrasErrorKeys({ hint: "something_new", code: "42501" })).toEqual(["not_allowed"]);
    expect(fieldExtrasErrorKeys({ hint: "", code: "22023" })).toEqual(["value_invalid"]);
    expect(fieldExtrasErrorKeys(null)).toEqual(["failed"]);
    expect(fieldExtrasErrorKeys({ hint: "never_heard_of_it" })).toEqual(["failed"]);
  });
});
