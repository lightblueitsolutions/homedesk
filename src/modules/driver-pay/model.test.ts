import { describe, expect, it } from "vitest";
import en from "@/locales/en/driverPay.json";
import {
  draftFromProfile,
  draftProblems,
  emptyProfile,
  ERROR_KEYS,
  errorKeysFrom,
  FIELDS_OF,
  isDay,
  isPlainNumber,
  isUuid,
  movable,
  needsConfirm,
  newRule,
  profileArgs,
  ruleText,
  RULE_TYPES,
  rulesArgs,
  statusTone,
  totalsByDriver,
  visibleFields,
  type PayoutLine,
} from "./model";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const money = (n: number) => `Rs ${n}`;

const line = (n: number, over: Partial<PayoutLine> = {}): PayoutLine => ({
  id: id(n),
  line_kind: "payout",
  status: "calculated",
  branch_id: id(90),
  branch_name: "Main",
  staff_id: null,
  external_driver_id: id(80),
  driver_name: "Auto Driver",
  is_external: true,
  profile_name: "Auto",
  job_numbers: [`LS-00000${n}`],
  first_job_id: id(100 + n),
  calculated_amount: 100,
  override_amount: null,
  override_reason: null,
  tip_amount: 0,
  payout_amount: 100,
  distance_km: 4,
  is_distance_known: true,
  order_value: 500,
  delivery_fee: 0,
  parts: [],
  correction_kind: null,
  is_full_time: false,
  corrects_payout_id: null,
  reason: null,
  is_driver_changed: false,
  business_date: "2026-11-23",
  created_at: "2026-11-23T10:00:00Z",
  approved_at: null,
  approved_by_name: null,
  settled_at: null,
  settled_by_name: null,
  can_settle: true,
  can_override: true,
  ...over,
});

describe("driver pay model", () => {
  it("checks ids and days", () => {
    expect(isUuid(id(1))).toBe(true);
    expect(isUuid("x")).toBe(false);
    expect(isDay("2026-11-23")).toBe(true);
    expect(isDay("2026-13-40")).toBe(false);
  });

  it("turns database refusals into known keys only", () => {
    expect(errorKeysFrom(null)).toEqual(["failed"]);
    expect(errorKeysFrom({ hint: "own_payout, junk" })).toEqual(["own_payout"]);
    expect(errorKeysFrom({ hint: "secret text", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: null, code: "P0001" })).toEqual(["failed"]);
  });

  it("has a sentence for every refusal, rule type, box and status", () => {
    const e = en as unknown as Record<string, Record<string, string>>;
    for (const k of ERROR_KEYS) expect(e.errors?.[k], k).toBeTruthy();
    for (const k of RULE_TYPES) expect(e.ruleType?.[k], k).toBeTruthy();
    for (const f of Object.values(FIELDS_OF).flat()) expect(e.field?.[f], f).toBeTruthy();
    for (const s of ["calculated", "approved", "settled"]) expect(e.status?.[s], s).toBeTruthy();
  });

  it("sends only the boxes a rule shows, empty ones left out", () => {
    const band = newRule("order_value_band");
    band.values.from_value = "1,000";
    band.values.amount = "20";
    band.values.percent = "5";
    expect(visibleFields(band)).toEqual(["from_value", "to_value", "amount"]);
    expect(rulesArgs([band])).toEqual([
      { rule_type: "order_value_band", from_value: "1000", amount: "20" },
    ]);
    band.pays = "percent";
    expect(rulesArgs([band])).toEqual([
      { rule_type: "order_value_band", from_value: "1000", percent: "5" },
    ]);
  });

  it("builds the save arguments from a draft and back", () => {
    const d = emptyProfile();
    d.name = "  Auto  ";
    d.rules = [newRule("distance_minimum")];
    d.rules[0]!.values = {
      ...d.rules[0]!.values,
      minimum_amount: "100",
      included_km: "5",
      per_km_amount: "22",
    };
    expect(profileArgs(d)).toEqual({
      profile_id: null,
      name: "Auto",
      is_tips_pass_through: true,
      is_full_time: false,
      rules: [
        {
          rule_type: "distance_minimum",
          minimum_amount: "100",
          included_km: "5",
          per_km_amount: "22",
        },
      ],
    });
    const back = draftFromProfile({
      id: id(1),
      name: "Auto",
      is_tips_pass_through: false,
      is_full_time: true,
      is_active: true,
      rules: [{ rule_type: "order_value_band", from_value: 0, percent: 5 }],
      driver_count: 0,
      line_count: 0,
    });
    expect(back.rules[0]!.pays).toBe("percent");
    expect(back.rules[0]!.values.percent).toBe("5");
  });

  it("finds problems before asking the database", () => {
    const d = emptyProfile();
    expect(draftProblems(d)).toContain("name_required");
    d.name = "Auto";
    d.rules[0]!.values.amount = "-5";
    expect(draftProblems(d)).toEqual(["rule_value_invalid"]);
    d.rules = [];
    expect(draftProblems(d)).toEqual(["rules_required"]);
    expect(isPlainNumber("1,200.50")).toBe(true);
    expect(isPlainNumber("1.234")).toBe(false);
  });

  it("says what each rule pays in one line", () => {
    expect(
      ruleText(
        { rule_type: "distance_minimum", minimum_amount: 100, included_km: 5, per_km_amount: 22 },
        money,
      ),
    ).toBe("Rs 100 up to 5 km, then Rs 22 per km");
    expect(ruleText({ rule_type: "distance_band", from_km: 5, amount: 60 }, money)).toBe(
      "5 km and more: Rs 60",
    );
    expect(
      ruleText({ rule_type: "order_value_band", from_value: 0, to_value: 1000, percent: 5 }, money),
    ).toBe("Orders Rs 0 to Rs 1000: 5% of the order");
    expect(ruleText({ rule_type: "delivery_fee_share", percent: 50 }, money)).toBe(
      "50% of the delivery fee",
    );
  });

  it("moves only lines the person may move from the right status", () => {
    const lines = [
      line(1),
      line(2, { status: "approved" }),
      line(3, { can_settle: false }),
      line(4, { status: "settled" }),
    ];
    const all = new Set(lines.map((l) => l.id));
    expect(movable(lines, all, "approved").map((l) => l.id)).toEqual([id(1)]);
    expect(movable(lines, all, "settled").map((l) => l.id)).toEqual([id(2)]);
  });

  it("holds back a line whose driver changed until its amount is set (DL-767)", () => {
    const flagged = line(5, { is_driver_changed: true });
    const confirmed = line(6, {
      is_driver_changed: true,
      override_amount: 0,
      override_reason: "Did not go",
    });
    expect(needsConfirm(flagged)).toBe(true);
    expect(needsConfirm(confirmed)).toBe(false);
    const both = [flagged, confirmed];
    expect(movable(both, new Set(both.map((l) => l.id)), "approved").map((l) => l.id)).toEqual([
      id(6),
    ]);
  });

  it("totals the pay per driver", () => {
    expect(
      totalsByDriver([
        line(1, { payout_amount: 100.1 }),
        line(2, { payout_amount: 44.2 }),
        line(3, {
          external_driver_id: null,
          staff_id: id(70),
          driver_name: "Bala",
          payout_amount: 10,
        }),
      ]),
    ).toEqual([
      { name: "Auto Driver", amount: 144.3 },
      { name: "Bala", amount: 10 },
    ]);
    expect(statusTone("settled")).toBe("brand");
  });
});
