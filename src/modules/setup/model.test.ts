import { describe, expect, it } from "vitest";
import { canFinish, nextStep, parseSetup, SETUP_STEPS, stepOfPath } from "./model";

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

describe("which step is next (DL-6423)", () => {
  const s = (done: string[], skipped: string[] = []) => ({ done, skipped, finished: false });
  it("is the first that is neither done nor skipped", () => {
    expect(nextStep(s([]))?.key).toBe("company");
    expect(nextStep(s(["company", "workspaces"]))?.key).toBe("branch");
    expect(nextStep(s(["company", "branch", "workspaces"], ["payment_modes"]))?.key).toBe(
      "transport",
    );
    expect(nextStep(s(SETUP_STEPS.map((x) => x.key)))).toBeNull();
  });
  it("knows the step a screen belongs to", () => {
    expect(stepOfPath("/settings/company")?.key).toBe("company");
    expect(stepOfPath("/branches/new")?.key).toBe("branch");
    expect(stepOfPath("/staff/123")?.key).toBe("staff");
    expect(stepOfPath("/settings/companyx")).toBeNull();
    expect(stepOfPath("/me")).toBeNull();
  });
});
