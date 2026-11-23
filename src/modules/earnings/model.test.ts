import { describe, expect, it } from "vitest";
import {
  actionable,
  draftFromRule,
  draftProblems,
  emptyDraft,
  emptyTier,
  ERROR_KEYS,
  errorKeysFrom,
  isDay,
  isMonth,
  isUuid,
  monthLabel,
  monthOf,
  nextTier,
  parseNumber,
  ruleArgs,
  sharesValid,
  shiftMonth,
  statusTone,
  tiersValid,
  type Line,
  type RuleData,
  type RuleDraft,
} from "./model";
import en from "@/locales/en/earnings.json";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const draft = (over: Partial<RuleDraft> = {}): RuleDraft => ({
  ...emptyDraft("2026-11-23"),
  rule_name: "Lab flat",
  workspace_ids: [id(1)],
  flat_amount: "50",
  ...over,
});

describe("earnings model", () => {
  it("checks ids, months and days", () => {
    expect(isUuid(id(1))).toBe(true);
    expect(isUuid("nope")).toBe(false);
    expect(isUuid(5)).toBe(false);
    expect(isMonth("2026-11")).toBe(true);
    expect(isMonth("2026-13")).toBe(false);
    expect(isDay("2026-11-23")).toBe(true);
    expect(isDay("2026-11-99")).toBe(false);
    expect(isDay("23-11-2026")).toBe(false);
  });

  it("turns database refusals into known keys only", () => {
    expect(errorKeysFrom(null)).toEqual(["failed"]);
    expect(errorKeysFrom({ hint: "rule_used, junk" })).toEqual(["rule_used"]);
    expect(errorKeysFrom({ hint: "secret text", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: null, code: "P0001" })).toEqual(["failed"]);
  });

  it("has a sentence for every refusal", () => {
    const errors = (en as { errors: Record<string, string> }).errors;
    for (const k of ERROR_KEYS) expect(errors[k], k).toBeTruthy();
  });

  it("reads numbers the way the database accepts them", () => {
    expect(parseNumber(" 1,250.5 ")).toBe("1250.5");
    expect(parseNumber("-1")).toBeNull();
    expect(parseNumber("1.234")).toBeNull();
    expect(parseNumber("")).toBeNull();
    expect(parseNumber("1234567890")).toBeNull();
  });

  it("starts a new rule with the spec defaults", () => {
    const d = emptyDraft("2026-11-23");
    expect(d.is_all_branches).toBe(true);
    expect(d.is_all_roles).toBe(true);
    expect(d.who_earns).toBe("job_team");
    expect(d.active_from).toBe("2026-11-23");
    expect(d.tiers).toEqual([emptyTier("1")]);
    expect(d.is_active).toBe(true);
  });

  it("loads a saved rule for editing", () => {
    const r: RuleData = {
      id: id(9),
      rule_name: "Tiered",
      is_all_branches: false,
      branch_ids: [id(2)],
      workspace_ids: [id(1)],
      who_earns: "first_entry",
      is_all_roles: false,
      role_ids: [id(3)],
      basis: "tiered",
      percent: null,
      flat_amount: null,
      tier_measure: "sales_this_month",
      active_from: "2026-11-01",
      active_to: null,
      is_active: false,
      is_used: true,
      tiers: [
        { from_value: 0, to_value: 1000, tier_amount: 20, tier_percent: null },
        { from_value: 1000.01, to_value: null, tier_amount: null, tier_percent: 2.5 },
      ],
    };
    const d = draftFromRule(r);
    expect(d.rule_id).toBe(id(9));
    expect(d.tiers[0]).toMatchObject({ from_value: "0", to_value: "1000", kind: "amount" });
    expect(d.tiers[1]).toMatchObject({ to_value: "", tier_percent: "2.5", kind: "percent" });
    expect(d.active_to).toBe("");
    expect(d.is_used).toBe(true);
    const bare = draftFromRule({
      ...r,
      tiers: [],
      tier_measure: null,
      percent: 3,
      is_used: undefined,
    });
    expect(bare.tiers).toEqual([emptyTier("1")]);
    expect(bare.tier_measure).toBe("jobs_this_month");
    expect(bare.percent).toBe("3");
    expect(bare.is_used).toBe(false);
  });

  it("sends only the chosen basis's fields", () => {
    const flat = ruleArgs(
      draft({ rule_name: "  Lab flat  ", is_all_branches: true, branch_ids: [id(2)] }),
    );
    expect(flat).toMatchObject({
      rule_name: "Lab flat",
      flat_amount: "50",
      branch_ids: [],
      active_to: null,
    });
    expect(flat).not.toHaveProperty("percent");
    expect(flat).not.toHaveProperty("tiers");
    expect(flat).not.toHaveProperty("rule_id");

    const pct = ruleArgs(draft({ rule_id: id(5), basis: "percent_of_sales", percent: " 2.5 " }));
    expect(pct).toMatchObject({ rule_id: id(5), percent: "2.5" });
    expect(pct).not.toHaveProperty("flat_amount");

    const tiered = ruleArgs(
      draft({
        basis: "tiered",
        is_all_roles: false,
        role_ids: [id(3)],
        tiers: [
          { from_value: "1", to_value: "10", tier_amount: "20", tier_percent: "9", kind: "amount" },
          { from_value: "11", to_value: "", tier_amount: "9", tier_percent: "1", kind: "percent" },
        ],
      }),
    );
    expect(tiered.role_ids).toEqual([id(3)]);
    expect(tiered.tiers).toEqual([
      { from_value: "1", to_value: "10", tier_amount: "20", tier_percent: null },
      { from_value: "11", to_value: null, tier_amount: null, tier_percent: "1" },
    ]);
  });

  it("finds problems before asking the database", () => {
    expect(draftProblems(draft())).toEqual([]);
    expect(
      draftProblems(
        draft({
          rule_name: "x",
          workspace_ids: [],
          is_all_branches: false,
          is_all_roles: false,
          flat_amount: "0",
          active_to: "2026-11-01",
        }),
      ),
    ).toEqual([
      "rule_name_invalid",
      "workspaces_required",
      "branches_required",
      "roles_required",
      "amount_invalid",
      "dates_invalid",
    ]);
    expect(draftProblems(draft({ basis: "percent_of_sales", percent: "101" }))).toEqual([
      "percent_invalid",
    ]);
    expect(draftProblems(draft({ basis: "tiered", tiers: [] }))).toEqual(["tiers_invalid"]);
    expect(draftProblems(draft({ active_from: "bad" }))).toEqual(["dates_invalid"]);
  });

  it("checks tiers: ordered, no overlap, only the last open", () => {
    const tier = (from: string, to: string, amount = "10") => ({
      ...emptyTier(from),
      to_value: to,
      tier_amount: amount,
    });
    expect(tiersValid([tier("1", "10"), tier("11", "")])).toBe(true);
    expect(tiersValid([])).toBe(false);
    expect(
      tiersValid(
        Array.from({ length: 21 }, (_, i) => tier(String(i * 10 + 1), String(i * 10 + 10))),
      ),
    ).toBe(false);
    expect(tiersValid([tier("1", "10"), tier("10", "")])).toBe(false);
    expect(tiersValid([tier("5", "4")])).toBe(false);
    expect(tiersValid([tier("1", ""), tier("2", "")])).toBe(false);
    expect(tiersValid([tier("1", "x")])).toBe(false);
    expect(tiersValid([tier("1", "", "")])).toBe(false);
    expect(tiersValid([{ ...tier("1", ""), kind: "percent", tier_percent: "101" }])).toBe(false);
    expect(tiersValid([{ ...tier("1", ""), kind: "percent", tier_percent: "5" }])).toBe(true);
  });

  it("starts the next tier just above the last", () => {
    expect(nextTier([], "jobs_this_month").from_value).toBe("1");
    expect(nextTier([{ ...emptyTier("1"), to_value: "10" }], "jobs_this_month").from_value).toBe(
      "11",
    );
    expect(
      nextTier([{ ...emptyTier("0"), to_value: "999.99" }], "sales_this_month").from_value,
    ).toBe("1000");
    expect(nextTier([emptyTier("1")], "jobs_this_month").from_value).toBe("");
  });

  it("gives each status its own tone", () => {
    expect(statusTone("pending_approval")).toBe("warn");
    expect(statusTone("approved")).toBe("info");
    expect(statusTone("settled")).toBe("brand");
    expect(statusTone("rejected")).toBe("danger");
  });

  it("moves between months", () => {
    expect(monthOf("2026-11-23")).toBe("2026-11");
    expect(shiftMonth("2026-01", -1)).toBe("2025-12");
    expect(shiftMonth("2026-12", 1)).toBe("2027-01");
    expect(monthLabel("2026-11")).toBe("November 2026");
  });

  it("acts only on selected lines that allow the action", () => {
    const line = (n: number, over: Partial<Line>) => ({ id: id(n), ...over }) as Line;
    const lines = [
      line(1, { can_decide: true, can_settle: false }),
      line(2, { can_decide: false, can_settle: true }),
      line(3, { can_decide: true, can_settle: true }),
    ];
    const sel = new Set([id(1), id(2)]);
    expect(actionable(lines, sel, "decide").map((l) => l.id)).toEqual([id(1)]);
    expect(actionable(lines, sel, "settle").map((l) => l.id)).toEqual([id(2)]);
  });

  it("accepts job shares only when they add up to exactly 100", () => {
    expect(sharesValid(["60", "40"])).toBe(true);
    expect(sharesValid(["33.33", "33.33", "33.34"])).toBe(true);
    expect(sharesValid(["100"])).toBe(false);
    expect(sharesValid(["60", "41"])).toBe(false);
    expect(sharesValid(["", "100"])).toBe(false);
    expect(sharesValid(["150", "-50"])).toBe(false);
  });
});
