import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { RuleEditor } from "./components/RuleEditor";
import type { RulesActions } from "./components/RulesScreen";
import en from "@/locales/en/earnings.json";
import type { Options, Preview, RuleDraft } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

// The rule editor: what is sent for each kind of rule, what is refused before anything is sent, and
// that the money terms of a rule that already paid somebody cannot be changed.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });

const options: Options = {
  today: "2026-11-23",
  workspaces: [
    {
      id: id(1),
      name: "Lab",
      is_active: true,
      team_split: "equal",
      is_lead_worker_used: false,
      lead_worker_share_percent: 0,
    },
  ],
  branches: [
    { id: id(2), name: "Main", is_active: true },
    { id: id(4), name: "North", is_active: true },
  ],
  roles: [
    { id: id(3), name: "Technician" },
    { id: id(5), name: "Driver" },
  ],
};
const draft = (over: Partial<RuleDraft> = {}): RuleDraft => ({
  rule_id: null,
  rule_name: "Lab rule",
  is_all_branches: true,
  branch_ids: [],
  workspace_ids: [id(1)],
  who_earns: "job_team",
  is_all_roles: true,
  role_ids: [],
  basis: "flat_per_job",
  percent: "",
  flat_amount: "50",
  first_amount: "",
  later_amount: "",
  earning_window: "12_months",
  tier_measure: "jobs_this_month",
  tiers: [{ from_value: "1", to_value: "", kind: "amount", tier_amount: "", tier_percent: "" }],
  active_from: "2026-11-01",
  active_to: "",
  is_active: true,
  is_used: false,
  ...over,
});
const show = (d: RuleDraft, preview: Preview = { mode: "amount", applies: true, lines: [] }) => {
  const actions: RulesActions = {
    loadRule: vi.fn(async () => null),
    save: vi.fn(async () => ok({ rule_id: id(9) })),
    setActive: vi.fn(async () => ok({ rule_id: id(9) })),
    continuePlan: vi.fn(async () => ok({ continued_id: id(9) })),
    preview: vi.fn(async () => ok(preview)),
  };
  const onClose = vi.fn();
  render(
    <RuleEditor initial={d} options={options} currency="INR" actions={actions} onClose={onClose} />,
  );
  return { actions, onClose };
};
const press = (name: string | RegExp) =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name }));
  });
const flip = (name: string | RegExp) => fireEvent.click(screen.getByRole("switch", { name }));
const type = (label: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });
const allPlaces = /^All branches/i;
const sent = (a: RulesActions) => vi.mocked(a.save).mock.calls.map((c) => c[0]);

describe("who and where a rule pays", () => {
  it("is not saved for chosen locations while none is chosen", async () => {
    const { actions, onClose } = show(draft());
    flip(allPlaces);
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).toMatch(/Choose at least one branch/i);
    expect(sent(actions)).toEqual([]);
    expect(onClose).not.toHaveBeenCalled();
    flip("North");
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({ is_all_branches: false, branch_ids: [id(4)] }),
    ]);
    expect(onClose).toHaveBeenCalledWith(true);
  });

  it("is not saved for chosen roles while none is chosen, and forgets one switched off", async () => {
    const { actions } = show(draft());
    flip(en.editor.allRoles);
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).toBe(en.errors.roles_required);
    flip("Technician");
    flip("Driver");
    flip("Technician");
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({ is_all_roles: false, role_ids: [id(5)] }),
    ]);
  });

  it("drops the chosen locations and roles when all are meant again", async () => {
    const { actions } = show(
      draft({
        is_all_branches: false,
        branch_ids: [id(2)],
        is_all_roles: false,
        role_ids: [id(3)],
      }),
    );
    flip(allPlaces);
    flip(en.editor.allRoles);
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({ branch_ids: [], role_ids: [], is_all_branches: true }),
    ]);
  });

  it("can pay the person of the first entry instead of the team", async () => {
    const { actions } = show(draft());
    await press(en.who.first_entry);
    await press(en.editor.save);
    expect(sent(actions)).toEqual([expect.objectContaining({ who_earns: "first_entry" })]);
  });
});

describe("what a rule pays", () => {
  it.each(["0", "101", "abc", ""])("refuses %j percent of sales", async (percent) => {
    const { actions } = show(draft());
    await press(en.basis.percent_of_sales);
    type(new RegExp(en.editor.percent), percent);
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).toBe(en.errors.percent_invalid);
    expect(sent(actions)).toEqual([]);
  });

  it("sends the percent and no flat amount left over from before", async () => {
    const { actions } = show(draft({ flat_amount: "50" }));
    await press(en.basis.percent_of_sales);
    type(new RegExp(en.editor.percent), "2.5");
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({ basis: "percent_of_sales", percent: "2.5" }),
    ]);
    expect(sent(actions)[0]).not.toHaveProperty("flat_amount");
  });

  it("starts each tier just above the last, and refuses tiers that overlap", async () => {
    const { actions } = show(draft({ basis: "tiered" }));
    const field = (label: string, i: number) => screen.getAllByLabelText(label)[i]!;
    const fill = (label: string, i: number, value: string) =>
      fireEvent.change(field(label, i), { target: { value } });
    fill(en.editor.tierTo, 0, "10");
    fill(en.editor.tierValue, 0, "20");
    await press(en.editor.addTier);
    expect(field(en.editor.tierFrom, 1)).toHaveProperty("value", "11");
    fireEvent.click(
      within(screen.getByRole("group", { name: `${en.editor.tierPays} 2` })).getByRole("button", {
        name: en.editor.tierPercent,
      }),
    );
    fill(en.editor.tierValue, 1, "3");
    fill(en.editor.tierFrom, 1, "10");
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).toBe(en.errors.tiers_invalid);
    expect(sent(actions)).toEqual([]);
    fill(en.editor.tierFrom, 1, "11");
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({
        tier_measure: "jobs_this_month",
        tiers: [
          { from_value: "1", to_value: "10", tier_amount: "20", tier_percent: null },
          { from_value: "11", to_value: null, tier_amount: null, tier_percent: "3" },
        ],
      }),
    ]);
  });

  it("starts the next tier one paisa above when sales are counted, and never removes the only one", async () => {
    show(draft({ basis: "tiered" }));
    expect(screen.queryByRole("button", { name: /Remove tier/ })).toBeNull();
    await press(en.measure.sales_this_month);
    type(en.editor.tierTo, "1000");
    await press(en.editor.addTier);
    expect(screen.getAllByLabelText(en.editor.tierFrom)[1]).toHaveProperty("value", "1000.01");
    await press("Remove tier 1");
    expect(screen.getAllByLabelText(en.editor.tierFrom)).toHaveLength(1);
    expect(screen.getByLabelText(en.editor.tierFrom)).toHaveProperty("value", "1000.01");
  });

  it("refuses an end before the start", async () => {
    const { actions } = show(draft());
    type(/^Active from/, "2026-12-01");
    type(/^Active to/, "2026-11-30");
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).toBe(en.errors.dates_invalid);
    type(/^Active to/, "2026-12-01");
    flip(en.editor.active);
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({
        active_from: "2026-12-01",
        active_to: "2026-12-01",
        is_active: false,
      }),
    ]);
  });

  it("can be earned as long as the recurring order runs", async () => {
    const { actions } = show(
      draft({
        basis: "plan_orders",
        who_earns: "plan_signer",
        first_amount: "50",
        later_amount: "0",
      }),
    );
    await press(en.window.plan);
    await press(en.editor.save);
    expect(sent(actions)).toEqual([expect.objectContaining({ earning_window: "plan" })]);
  });
});

describe("a rule that has already paid", () => {
  it("can be renamed, paused and ended, but its money terms are fixed", async () => {
    const { actions, onClose } = show(draft({ rule_id: id(8), is_used: true }));
    const off = (el: HTMLElement) => el.matches(":disabled");
    expect(off(screen.getByLabelText(new RegExp(en.editor.flatAmount)))).toBe(true);
    expect(off(screen.getByLabelText(/^Active from/))).toBe(true);
    for (const name of [en.basis.percent_of_sales, en.basis.tiered, en.who.first_entry])
      expect(off(screen.getByRole("button", { name }))).toBe(true);
    expect(off(screen.getByRole("switch", { name: "Lab" }))).toBe(true);
    expect(off(screen.getByRole("switch", { name: en.editor.allRoles }))).toBe(true);
    type(new RegExp(en.editor.name), "Old lab rule");
    type(/^Active to/, "2026-12-31");
    await press(en.editor.save);
    expect(sent(actions)).toEqual([
      expect.objectContaining({
        rule_id: id(8),
        rule_name: "Old lab rule",
        flat_amount: "50",
        active_to: "2026-12-31",
      }),
    ]);
    expect(onClose).toHaveBeenCalledWith(true);
  });

  it("keeps the amount and the length of a recurring rule fixed too", () => {
    show(
      draft({
        rule_id: id(8),
        is_used: true,
        basis: "plan_orders",
        first_amount: "100",
        later_amount: "20",
      }),
    );
    const off = (el: HTMLElement) => el.matches(":disabled");
    expect(off(screen.getByLabelText(new RegExp(en.editor.laterAmount)))).toBe(true);
    expect(off(screen.getByRole("button", { name: en.window["12_months"] }))).toBe(true);
  });

  it("stays open with the reason when the database refuses the change", async () => {
    const { actions, onClose } = show(draft());
    vi.mocked(actions.save).mockResolvedValue({ ok: false, errors: ["rule_used"] } as never);
    await press(en.editor.save);
    expect(screen.getByRole("alert").textContent).not.toBe("");
    expect(onClose).not.toHaveBeenCalled();
    await press(en.common.cancel);
    expect(onClose).toHaveBeenCalledWith(false);
  });
});

describe("the preview", () => {
  const asked = (a: RulesActions) => vi.mocked(a.preview).mock.calls.map((c) => c[0]);

  it("asks nothing for a rule that could not be saved, and says why", async () => {
    const { actions } = show(draft({ flat_amount: "" }));
    await press(en.preview.run);
    expect(asked(actions)).toEqual([]);
    expect(screen.getByRole("alert").textContent).toBe(en.errors.amount_invalid);
  });

  it("takes a real job by its number, with no typed amount beside it", async () => {
    const { actions } = show(draft(), {
      mode: "job",
      applies: false,
      reason: "redo_visit",
      lines: [],
    });
    type(en.preview.jobNumber, "LS-000001");
    await press(en.preview.run);
    expect(asked(actions)).toEqual([
      expect.objectContaining({ jobNumber: "LS-000001", amount: "0", teamSize: 1 }),
    ]);
    expect(screen.getByRole("status").textContent).toBe(en.preview.reason.redo_visit);
  });

  it("keeps the team between one and ten people and shows who gets what", async () => {
    const { actions } = show(
      draft({
        basis: "tiered",
        tiers: [
          { from_value: "1", to_value: "", kind: "amount", tier_amount: "20", tier_percent: "" },
        ],
      }),
      {
        mode: "amount",
        applies: true,
        sales: 1000,
        lines: [
          {
            label: "",
            is_lead: true,
            amount: 12,
            share_percent: 60,
            tier: 1,
            place: null,
            rule_amount: 20,
            split: "lead_share",
          },
          {
            label: "",
            is_lead: false,
            amount: 0,
            share_percent: 40,
            place: null,
            rule_amount: 20,
            split: "lead_share",
          },
        ],
      },
    );
    await press(en.preview.byAmount);
    type(en.preview.amount, "1000");
    type(en.preview.teamSize, "50");
    type(en.preview.monthSoFar, "7");
    flip(en.preview.withLead);
    await press(en.preview.run);
    type(en.preview.teamSize, "0");
    await press(en.preview.run);
    expect(asked(actions)).toEqual([
      expect.objectContaining({
        jobNumber: "",
        amount: "1000",
        teamSize: 10,
        withLead: true,
        monthSoFar: "7",
      }),
      expect.objectContaining({ teamSize: 1 }),
    ]);
    const people = within(screen.getByRole("status")).getAllByRole("listitem");
    expect(people.map((p) => p.textContent)).toEqual([
      "Person 1 · Lead₹12.0060% share · Tier 1",
      "Person 2₹0.0040% share · No tier reached",
    ]);
  });
});
