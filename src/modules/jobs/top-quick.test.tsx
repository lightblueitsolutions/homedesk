import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { flattenTopQuick, pickTopQuickButtons, type TopQuickButton } from "./top-quick";
import { TopQuickEntry } from "./components/TopQuickEntry";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const CLINIC = id(1);
const PHARMACY = id(2);
const MYLAPORE = id(10);
const KOCHI = id(11);
const OTHER = id(12);

const base = {
  myBranchIds: [MYLAPORE, KOCHI],
  buttons: [
    {
      id: id(100),
      workspace_id: CLINIC,
      label: "Emergency Visit",
      colour: "red",
      icon: "phone",
      is_active: true,
      sort_order: 0,
    },
  ],
  buttonBranches: [{ button_id: id(100), branch_id: MYLAPORE, is_enabled: true }],
  branchWorkspaces: [
    { branch_id: MYLAPORE, workspace_id: CLINIC, is_enabled: true },
    { branch_id: KOCHI, workspace_id: CLINIC, is_enabled: true },
    { branch_id: OTHER, workspace_id: CLINIC, is_enabled: true },
  ],
  branches: [
    { id: MYLAPORE, name: "Mylapore", is_active: true },
    { id: KOCHI, name: "Kochi", is_active: true },
    { id: OTHER, name: "Other", is_active: true },
  ],
  workspaces: [
    { id: CLINIC, display_name: "Clinic", is_active: true, sort_order: 1 },
    { id: PHARMACY, display_name: "Pharmacy", is_active: true, sort_order: 0 },
  ],
};

describe("pickTopQuickButtons (DL-5100)", () => {
  it("shows a button in its selected branch to a person of that branch", () => {
    const out = pickTopQuickButtons(base);
    expect(out).toEqual([
      {
        id: id(100),
        workspaceId: CLINIC,
        workspaceName: "Clinic",
        label: "Emergency Visit",
        colour: "red",
        icon: "phone",
        branches: [{ id: MYLAPORE, name: "Mylapore" }],
      },
    ]);
  });

  it("hides it from people whose branches are not selected for the button", () => {
    expect(pickTopQuickButtons({ ...base, myBranchIds: [KOCHI] })).toEqual([]);
    expect(
      pickTopQuickButtons({
        ...base,
        myBranchIds: [KOCHI, OTHER],
        buttonBranches: [{ button_id: id(100), branch_id: MYLAPORE, is_enabled: true }],
      }),
    ).toEqual([]);
  });

  it("hides it when the branch is switched off for the button", () => {
    expect(
      pickTopQuickButtons({
        ...base,
        buttonBranches: [{ button_id: id(100), branch_id: MYLAPORE, is_enabled: false }],
      }),
    ).toEqual([]);
  });

  it("hides it when the button, its workspace or the branch is off", () => {
    expect(
      pickTopQuickButtons({ ...base, buttons: [{ ...base.buttons[0]!, is_active: false }] }),
    ).toEqual([]);
    expect(
      pickTopQuickButtons({
        ...base,
        workspaces: [{ id: CLINIC, display_name: "Clinic", is_active: false, sort_order: 1 }],
      }),
    ).toEqual([]);
    expect(
      pickTopQuickButtons({
        ...base,
        branches: [{ id: MYLAPORE, name: "Mylapore", is_active: false }],
      }),
    ).toEqual([]);
  });

  it("hides it in a branch that does not offer the button's workspace", () => {
    expect(
      pickTopQuickButtons({
        ...base,
        branchWorkspaces: [{ branch_id: MYLAPORE, workspace_id: CLINIC, is_enabled: false }],
      }),
    ).toEqual([]);
  });

  it("lists every selected branch of the person, and orders by workspace", () => {
    const out = pickTopQuickButtons({
      ...base,
      buttons: [
        ...base.buttons,
        {
          id: id(101),
          workspace_id: PHARMACY,
          label: "Urgent medicine",
          colour: "amber",
          is_active: true,
          sort_order: 0,
        },
      ],
      buttonBranches: [
        { button_id: id(100), branch_id: MYLAPORE, is_enabled: true },
        { button_id: id(100), branch_id: KOCHI, is_enabled: true },
        { button_id: id(101), branch_id: KOCHI, is_enabled: true },
      ],
      branchWorkspaces: [
        ...base.branchWorkspaces,
        { branch_id: KOCHI, workspace_id: PHARMACY, is_enabled: true },
      ],
    });
    expect(out.map((b) => b.label)).toEqual(["Urgent medicine", "Emergency Visit"]);
    expect(out[1]!.branches.map((b) => b.name)).toEqual(["Kochi", "Mylapore"]);
  });
});

describe("flattenTopQuick", () => {
  it("reads the one embedded answer the same as the separate lists", () => {
    const embedded = [
      {
        ...base.buttons[0]!,
        workspaces: base.workspaces[0],
        quick_entry_button_branches: [
          {
            button_id: id(100),
            branch_id: MYLAPORE,
            is_enabled: true,
            branches: {
              id: MYLAPORE,
              name: "Mylapore",
              is_active: true,
              branch_workspaces: [{ branch_id: MYLAPORE, workspace_id: CLINIC, is_enabled: true }],
            },
          },
          // A branch the person cannot read comes back empty.
          { button_id: id(100), branch_id: OTHER, is_enabled: true, branches: null },
        ],
      },
    ];
    expect(
      pickTopQuickButtons({ myBranchIds: [MYLAPORE, OTHER], ...flattenTopQuick(embedded) }),
    ).toEqual(pickTopQuickButtons(base));
  });
});

const button = (over: Partial<TopQuickButton> = {}): TopQuickButton => ({
  id: id(100),
  workspaceId: CLINIC,
  workspaceName: "Clinic",
  label: "Emergency Visit",
  colour: "red",
  icon: "phone",
  branches: [{ id: MYLAPORE, name: "Mylapore" }],
  ...over,
});

describe("TopQuickEntry", () => {
  it("shows the icon the Owner chose, on the bar and in the phone's list", () => {
    const three = [1, 2, 3].map((n) => button({ id: id(100 + n), label: `B${n}`, icon: "truck" }));
    render(<TopQuickEntry buttons={three} countryCode="+91" submit={vi.fn()} />);
    fireEvent.click(screen.getByRole("button", { name: "Quick Entry" }));
    expect(document.querySelectorAll('[data-icon="truck"]')).toHaveLength(6);
  });

  it("shows nothing without buttons", () => {
    const { container } = render(<TopQuickEntry buttons={[]} countryCode="+91" submit={vi.fn()} />);
    expect(container.innerHTML).toBe("");
  });

  it("opens the button and saves in its only branch", async () => {
    const submit = vi.fn(async () => ({
      ok: true as const,
      data: { jobs: [{ id: id(900), job_number: "CL-000001" }] },
    }));
    render(<TopQuickEntry buttons={[button()]} countryCode="+91" submit={submit} />);
    fireEvent.click(screen.getByRole("button", { name: "Emergency Visit (Clinic)" }));
    const mobile = await screen.findByRole("textbox", { name: /Mobile/ });
    expect(screen.queryByLabelText(/Choose/)).toBeNull();
    fireEvent.change(mobile, {
      target: { value: "9847012345" },
    });
    // The name stays empty: the number alone is enough (DL-5940).
    expect(screen.getByRole("textbox", { name: "Name" })).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    expect(submit).toHaveBeenCalledTimes(1);
    const [input, key] = submit.mock.calls[0] as unknown as [Record<string, unknown>, string];
    expect(input).toMatchObject({
      buttonId: id(100),
      branchId: MYLAPORE,
      customerName: null,
    });
    expect(typeof key).toBe("string");
  });

  it("asks for the branch when the button is on in two of the person's branches", async () => {
    const submit = vi.fn(async () => ({ ok: false as const, errors: [] }));
    render(
      <TopQuickEntry
        buttons={[
          button({
            branches: [
              { id: KOCHI, name: "Kochi" },
              { id: MYLAPORE, name: "Mylapore" },
            ],
          }),
        ]}
        countryCode="+91"
        submit={submit}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Emergency Visit (Clinic)" }));
    const select = await screen.findByRole("combobox");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    expect(submit).not.toHaveBeenCalled();
    fireEvent.change(select, { target: { value: KOCHI } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    const [input] = submit.mock.calls[0] as unknown as [Record<string, unknown>];
    expect(input).toMatchObject({ branchId: KOCHI });
  });
});
