import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import autofix from "../../.github/sentry-autofix.json";
// @ts-expect-error plain JS helper shared with the CI gates
import * as parts from "../../scripts/test-parts.mjs";

const workflow = readFileSync(".github/workflows/ci.yml", "utf8");

describe("the long gates in parts (DL-5263)", () => {
  it("puts every database test file into exactly one part, also one nobody has measured", () => {
    const files: string[] = [...parts.databaseFiles(), "zz_new.test.sql", "zz_new_speed.test.sql"];
    const plan: string[][] = parts.databasePlan(files);
    expect(plan).toHaveLength(parts.DATABASE_PARTS);
    expect(plan.flat().sort()).toEqual([...files].sort());
    for (const part of plan) {
      expect(part.length).toBeGreaterThan(0);
      expect(part).toEqual([...part].sort());
    }
  });

  it("puts every browser test file into exactly one part", () => {
    for (const file of parts.browserFiles() as string[]) {
      const takes = [1, 2, 3].filter((n) => {
        const plan = parts.browserPlan(`${n}/3`);
        return (parts.BROWSER_STEPS as string[]).some((step) => plan[step]?.test(file));
      });
      expect(takes, file).toHaveLength(1);
      const all = parts.browserPlan("");
      expect(
        (parts.BROWSER_STEPS as string[]).filter((step) => all[step].test(file)),
        file,
      ).toHaveLength(1);
    }
  });

  it("stops at a part it does not know instead of running nothing", () => {
    for (const wrong of ["4/3", "0/3", "1/2", "2", "", undefined])
      expect(() => parts.parsePart(wrong, 3), String(wrong)).toThrow("is not a part");
    expect(parts.parsePart("2/3", 3)).toBe(2);
  });

  it("runs the parts the workflow starts, and the fix robot waits for each of them", () => {
    const jobs = [...workflow.matchAll(/name: (.+), part \$\{\{ matrix\.part \}\} of (\d)\n/g)];
    const lists = [...workflow.matchAll(/^ {8}part: \[([\d, ]+)\]$/gm)].map((m) =>
      m[1]!.split(",").map(Number),
    );
    expect(jobs.map((j) => Number(j[2]))).toEqual([parts.BROWSER_PARTS, parts.DATABASE_PARTS]);
    expect(lists).toEqual([
      [1, 2, 3],
      [1, 2, 3],
    ]);
    const names = jobs.flatMap((j, i) => lists[i]!.map((n) => `${j[1]}, part ${n} of ${j[2]}`));
    expect(autofix.required_checks).toEqual(expect.arrayContaining(names));
    expect(
      autofix.required_checks.filter((n) => n.includes("gates (") || n.includes("part ")),
    ).toHaveLength(names.length);
    for (const n of lists.flat())
      expect(workflow).toContain(`ran_${n}: \${{ steps.ran.outputs.ran_${n} }}`);
  });
});

describe("the proof that no test is left out", () => {
  const files = ["a.test.sql", "b.test.sql", "c.test.sql"];
  const good = [{ "a.test.sql": 3, "c.test.sql": 1 }, { "b.test.sql": 9 }];
  const problems = (ran: unknown, more = {}) =>
    parts.partProblems({ what: "Tests", files, ran, ...more }) as string[];

  it("is content when every file ran once", () => expect(problems(good)).toEqual([]));

  it.each([
    ["a file no part ran", [{ "a.test.sql": 3 }, { "b.test.sql": 9 }], "c.test.sql ran in no part"],
    ["a file that ran twice", [good[0], { ...good[1], "a.test.sql": 3 }], "in more than one part"],
    ["a part that says nothing", [good[0], null], "part 2: did not say what it ran"],
    ["a file without a test", [good[0], { "b.test.sql": 0 }], "b.test.sql ran without a test"],
    ["a file nobody knows", [good[0], { ...good[1], "x.test.sql": 1 }], "is not in the folder"],
  ])("is red for %s", (_name, ran, says) => {
    expect(problems(ran).join("\n")).toContain(says);
  });

  it("is red when fewer tests ran than there are, and when the sign-in is missing in a part", () => {
    const listed = { "a.test.sql": 3, "b.test.sql": 10, "c.test.sql": 1 };
    expect(problems(good, { listed })).toEqual(["Tests: b.test.sql has 10 tests, 9 ran."]);
    expect(problems(good, { everyPart: ["setup.ts"] })).toEqual([
      "Tests, part 1: setup.ts did not run.",
      "Tests, part 2: setup.ts did not run.",
    ]);
  });

  it("counts what ran from the browser's own result, and never a skipped test", () => {
    const spec = (file: string, ...status: string[]) => ({
      file,
      tests: status.map((s) => ({ results: [{ status: s }] })),
    });
    const result = {
      suites: [
        { specs: [spec("e2e/a.spec.ts", "passed", "skipped")] },
        { suites: [{ specs: [spec("e2e/b.spec.ts", "passed")] }] },
      ],
    };
    expect(parts.browserCounts(result)).toEqual({ "e2e/a.spec.ts": 1, "e2e/b.spec.ts": 1 });
    expect(parts.browserCounts(result, { listed: true })).toEqual({
      "e2e/a.spec.ts": 2,
      "e2e/b.spec.ts": 1,
    });
  });
});
