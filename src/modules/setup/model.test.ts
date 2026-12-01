import { describe, expect, it } from "vitest";
import { canFinish, parseSetup, SETUP_STEPS } from "./model";

describe("setup wizard model", () => {
  it("treats no saved row as finished", () => {
    expect(parseSetup(null).finished).toBe(true);
  });
  it("reads saved progress", () => {
    const s = parseSetup({ done_steps: ["company"], skipped_steps: ["staff"], finished_at: null });
    expect(s).toEqual({ done: ["company"], skipped: ["staff"], finished: false });
  });
  it("needs steps 1 to 3 to finish", () => {
    expect(canFinish({ done: ["company", "branch"], skipped: [], finished: false })).toBe(false);
    expect(
      canFinish({ done: ["company", "branch", "workspaces"], skipped: [], finished: false }),
    ).toBe(true);
  });
  it("has eight steps before the summary, three required", () => {
    expect(SETUP_STEPS).toHaveLength(8);
    expect(SETUP_STEPS.filter((s) => s.required).map((s) => s.key)).toEqual([
      "company",
      "branch",
      "workspaces",
    ]);
  });
});
