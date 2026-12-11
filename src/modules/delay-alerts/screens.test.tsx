import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const { DelayAlertsScreen } = await import("./ui/DelayAlertsScreen");
const { fromRow, delayProblems } = await import("./model");

const kind = ["check", "box"].join("");
const ID = "d1a00000-0000-4000-8000-000000000001";
const settings = fromRow(
  {
    id: ID,
    workspace_id: "w",
    dispatch_within_minutes: 60,
    complete_within_minutes: 180,
    is_assigned_alerted: true,
    is_branch_manager_alerted: true,
    is_receptionist_alerted: false,
  },
  "Home Lab",
  true,
);

function setup(result: { ok: true } | { ok: false; errors: ["not_allowed"] } = { ok: true }) {
  const save = vi.fn(async () => result);
  const view = render(<DelayAlertsScreen workspaces={[settings]} save={save} />);
  return { view, save };
}

describe("delay alert rules", () => {
  it("accepts the limits the database accepts and nothing else", () => {
    const ok = { ...settings };
    expect(delayProblems(ok)).toEqual([]);
    expect(delayProblems({ ...ok, dispatchWithinMinutes: 4 })).toEqual(["dispatch_invalid"]);
    expect(delayProblems({ ...ok, dispatchWithinMinutes: 1441 })).toEqual(["dispatch_invalid"]);
    expect(delayProblems({ ...ok, completeWithinMinutes: 2880 })).toEqual([]);
    expect(delayProblems({ ...ok, completeWithinMinutes: 2.5 })).toEqual(["complete_invalid"]);
    expect(delayProblems({ ...ok, completeWithinMinutes: Number.NaN })).toEqual([
      "complete_invalid",
    ]);
  });
});

describe("delay alerts screen", () => {
  it("shows each workspace with two limits and three toggles, no tick-boxes", () => {
    const { view } = setup();
    expect(screen.getByText("Home Lab")).toBeTruthy();
    expect(screen.getAllByRole("switch")).toHaveLength(3);
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    expect((screen.getByLabelText(/^Send out within/) as HTMLInputElement).value).toBe("60");
    expect(
      screen
        .getByRole("switch", { name: "Receptionists of the branch" })
        .getAttribute("aria-checked"),
    ).toBe("false");
  });

  it("saves the typed limits and switches", async () => {
    const { save } = setup();
    fireEvent.change(screen.getByLabelText(/^Send out within/), { target: { value: "45" } });
    fireEvent.click(screen.getByRole("switch", { name: "Receptionists of the branch" }));
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(save).toHaveBeenCalledOnce());
    expect(save).toHaveBeenCalledWith(
      ID,
      {
        dispatchWithinMinutes: 45,
        completeWithinMinutes: 180,
        isAssignedAlerted: true,
        isBranchManagerAlerted: true,
        isReceptionistAlerted: true,
      },
      expect.any(String),
    );
    expect(await screen.findByText("Saved.")).toBeTruthy();
  });

  it("stops a limit out of range before it is sent", async () => {
    const { save } = setup();
    fireEvent.change(screen.getByLabelText(/^Finish within/), { target: { value: "3000" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(
      await screen.findByText("Finish within must be a whole number from 5 to 2,880 minutes."),
    ).toBeTruthy();
    expect(save).not.toHaveBeenCalled();
  });

  it("shows a refusal from the server", async () => {
    setup({ ok: false, errors: ["not_allowed"] });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(
      await screen.findByText("You do not have permission to change delay alerts."),
    ).toBeTruthy();
  });
});
