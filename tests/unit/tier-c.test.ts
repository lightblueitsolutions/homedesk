import { describe, expect, it } from "vitest";
// @ts-expect-error plain JS helper shared with the CI gate
import { approvalFiles, cardIds, isTierC, unapproved } from "../../scripts/check-tier-c.mjs";

describe("Tier C marker", () => {
  it("marks database, seed data, checks and CI as Tier C", () => {
    const files = [
      "supabase/migrations/2026_x.sql",
      "supabase/seed/demo.sql",
      ".github/workflows/ci.yml",
      "scripts/check-no-checkbox.mjs",
      "playwright.config.ts",
      "vitest.config.mts",
      "eslint.config.mjs",
      "tests/widths/sideways-scroll.spec.ts",
      "tests/e2e/checkbox-ban.spec.ts",
      "docs/approvals/p1-m1.md",
      "src/modules/money/registry.ts",
    ];
    expect(isTierC(files)).toEqual(files);
  });
  it("leaves ordinary screens and module tests alone", () => {
    const files = [
      "src/modules/jobs/List.tsx",
      "tests/e2e/jobs/list.spec.ts",
      "docs/decision-log.md",
      "src/locales/en/jobs.json",
    ];
    expect(isTierC(files)).toEqual([]);
  });
});

describe("approvals", () => {
  it("only approved cards pass, and only the exact id counts", () => {
    const text = "TC-P1M2-01 · Approved · 26 Nov\nTC-P1M2-02 · Pending";
    expect(unapproved(["TC-P1M2-01", "TC-P1M2-02", "TC-P1M2-03"], text)).toEqual([
      "TC-P1M2-02",
      "TC-P1M2-03",
    ]);
  });
  it("does not let a longer id, a refusal or a later word approve a card", () => {
    const text = [
      "TC-P1M1-010 · Approved · 26 Nov",
      "TC-P1M1-02 · Not approved",
      "TC-P1M1-03 · Pending (Approved later?)",
      "Note: TC-P1M1-04 is waiting; TC-P1M1-05 · Approved",
      "| TC-P1M1-06 | Approved | 23 Nov 2026 |",
      "- TC-P1M1-07 · Approved · 23 Nov 2026 · chat message",
    ].join("\n");
    expect(
      unapproved(
        ["TC-P1M1-01", "TC-P1M1-02", "TC-P1M1-03", "TC-P1M1-04", "TC-P1M1-06", "TC-P1M1-07"],
        text,
      ),
    ).toEqual(["TC-P1M1-01", "TC-P1M1-02", "TC-P1M1-03", "TC-P1M1-04"]);
  });
  it("reads card ids from a description once each", () => {
    expect(cardIds("Cards: TC-P1M2-01, TC-P1M2-02 and TC-P1M2-01 again")).toEqual([
      "TC-P1M2-01",
      "TC-P1M2-02",
    ]);
    expect(cardIds(undefined)).toEqual([]);
  });
  it("treats approval files, not the README, as approvals", () => {
    expect(
      approvalFiles(["docs/approvals/README.md", "docs/approvals/p1-m1.md", "docs/other.md"]),
    ).toEqual(["docs/approvals/p1-m1.md"]);
  });
});
