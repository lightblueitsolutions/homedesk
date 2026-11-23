import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { WorkspaceHome } from "./components/WorkspaceHome";
import { JobSettingsScreen } from "./components/JobSettingsScreen";
import { DuplicateWarning } from "./components/DuplicateWarning";
import type { Board, BoardJob } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const job = (n: number, over: Partial<BoardJob>): BoardJob => ({
  id: id(n),
  job_number: `PD-00000${n}`,
  branch_id: id(90),
  stage_id: id(50),
  is_pending_lead: false,
  is_number_pending: false,
  is_deferred: false,
  call_back_on: null,
  trip_id: null,
  cancel_requested: false,
  needs_text: `Needs ${n}`,
  requested_on: "2026-11-22",
  requested_window: null,
  order_source: "phone",
  entered_at: "2026-11-22T10:00:00Z",
  stage_changed_at: "2026-11-22T10:30:00Z",
  customer_name: `Customer ${n}`,
  assigned_name: null,
  ...over,
});
const board: Board = {
  server_time: "2026-11-22T10:45:00Z",
  completed_today: 2,
  stages: [
    { id: id(50), name: "New", tag: "new", colour: null },
    { id: id(51), name: "Packing", tag: "ready", colour: null },
  ],
  jobs: [
    job(1, { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:40:00Z" }),
    job(2, { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:20:00Z" }),
    job(3, {}),
  ],
};

function home(actions = {}) {
  return render(
    <WorkspaceHome
      workspaces={[
        {
          id: id(70),
          name: "Delivery",
          type: "product_delivery",
          isPendingLeadsOn: true,
          branchIds: [id(90)],
        },
      ]}
      branches={[{ id: id(90), name: "Main" }]}
      buttons={[]}
      workspaceId={id(70)}
      branchId={null}
      initialBoard={board}
      timeZone="Asia/Kolkata"
      canCreate
      canConfirm
      actions={{
        refresh: vi.fn(async () => board),
        confirm: vi.fn(async () => ({ ok: true as const, data: undefined })),
        quickEntry: vi.fn(),
        ...actions,
      }}
    />,
  );
}

describe("workspace home", () => {
  it("shows pending leads first, oldest on top, with a live waiting timer", () => {
    home();
    const leads = screen.getByRole("heading", { name: /Pending leads/ }).closest("section")!;
    const numbers = [...leads.querySelectorAll(".jobs-number")].map((a) => a.textContent);
    expect(numbers).toEqual(["PD-000002", "PD-000001"]);
    // Timers start from the database's time: the oldest lead has waited 25 minutes.
    expect(leads.textContent).toContain("25m 00s");
  });

  it("shows every open stage with both timers on each job", () => {
    home();
    expect(screen.getByRole("heading", { name: /Packing/ })).toBeTruthy();
    const card = screen.getByText("PD-000003").closest("li")!;
    expect(card.textContent).toContain("Since entry");
    expect(card.textContent).toContain("45m 00s");
    expect(card.textContent).toContain("In this stage");
    expect(card.textContent).toContain("15m 00s");
  });

  it("confirms a lead from the home screen", async () => {
    const confirm = vi.fn(async () => ({ ok: true as const, data: undefined }));
    home({ confirm });
    await act(async () => {
      fireEvent.click(screen.getAllByRole("button", { name: /Confirm order/ })[0]!);
    });
    expect(confirm).toHaveBeenCalledWith(id(2));
  });

  it("alerts when a new pending lead arrives", async () => {
    vi.useFakeTimers();
    const next: Board = {
      ...board,
      jobs: [...board.jobs, job(4, { is_pending_lead: true, stage_id: null })],
    };
    home({ refresh: vi.fn(async () => next) });
    await act(async () => {
      vi.advanceTimersByTime(15_000);
    });
    vi.useRealTimers();
    expect(screen.getByRole("alert").textContent).toContain("New pending lead waiting (1)");
  });
});

describe("duplicate guard", () => {
  it("links the open job and continues only with a reason", () => {
    const onContinue = vi.fn();
    render(
      <DuplicateWarning
        duplicates={[{ id: id(4), job_number: "LS-000004" }]}
        busy={false}
        onBack={vi.fn()}
        onContinue={onContinue}
      />,
    );
    expect(screen.getByRole("link", { name: /LS-000004/ }).getAttribute("href")).toBe(
      `/jobs/${id(4)}`,
    );
    const go = screen.getByRole("button", { name: "Continue anyway" }) as HTMLButtonElement;
    expect(go.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Why is this a new job/), {
      target: { value: "  Second sample  " },
    });
    fireEvent.click(go);
    expect(onContinue).toHaveBeenCalledWith("Second sample");
  });
});

describe("job rules", () => {
  it("reads a time typed any way and saves it", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { autoCancelAt: "15:30" } }));
    render(
      <JobSettingsScreen
        autoCancelAt="03:00:00"
        isCompletionAssignedOnly={false}
        canEdit
        save={save}
      />,
    );
    const input = screen.getByDisplayValue("3:00 AM");
    fireEvent.change(input, { target: { value: "3.30pm" } });
    expect(screen.getByText("Reads as 3:30 PM.")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch"));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save" }));
    });
    expect(save).toHaveBeenCalledWith({ autoCancelAt: "3.30pm", isCompletionAssignedOnly: true });
  });
});
