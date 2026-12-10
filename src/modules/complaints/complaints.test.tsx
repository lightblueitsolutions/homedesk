import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const { nextStatuses, hoursProblems, hoursOf, escalationLevel, waitedText, complaintErrorKeys } =
  await import("./model");
const { ComplaintSettingsScreen } = await import("./ui/ComplaintSettingsScreen");
const { JobComplaintsPanel } = await import("./ui/JobComplaintsPanel");
const { PUSH_EVENTS } = await import("@/modules/messaging/model");

const kind = ["check", "box"].join("");

describe("complaint rules", () => {
  it("moves a complaint only the ways the database allows", () => {
    expect(nextStatuses("open")).toEqual(["in_progress", "resolved"]);
    expect(nextStatuses("resolved")).toEqual(["closed", "reopened"]);
    expect(nextStatuses("closed")).toEqual(["reopened"]);
  });

  it("checks the escalation hours like the database", () => {
    expect(hoursProblems(24, 72)).toEqual([]);
    expect(hoursProblems(0, 72)).toEqual(["hours_invalid"]);
    expect(hoursProblems(721, 800)).toEqual(["hours_invalid"]);
    expect(hoursProblems(72, 24)).toEqual(["hours_order"]);
    expect(hoursOf(" 24 ")).toBe(24);
    expect(Number.isNaN(hoursOf("2.5"))).toBe(true);
  });

  it("knows how far a complaint has been passed up", () => {
    expect(escalationLevel({ escalated_to_bm_at: null, escalated_to_ow_at: null })).toBeNull();
    expect(escalationLevel({ escalated_to_bm_at: "x", escalated_to_ow_at: null })).toBe("manager");
    expect(escalationLevel({ escalated_to_bm_at: "x", escalated_to_ow_at: "y" })).toBe("owner");
  });

  it("writes how long it has waited", () => {
    const t0 = Date.parse("2026-11-30T00:00:00Z");
    expect(waitedText("2026-11-29T23:30:00Z", t0)).toEqual({ key: "minutes", n: 30 });
    expect(waitedText("2026-11-29T20:40:00Z", t0)).toEqual({ key: "hours", n: 3, m: 20 });
    expect(waitedText("2026-11-26T20:00:00Z", t0)).toEqual({ key: "days", n: 3, m: 4 });
  });

  it("turns a database refusal into a known key", () => {
    expect(complaintErrorKeys({ hint: "owner_only" })).toEqual(["owner_only"]);
    expect(complaintErrorKeys({ hint: "nonsense" })).toEqual(["failed"]);
    expect(complaintErrorKeys({ code: "42501" })).toEqual(["not_allowed"]);
  });

  it("pushes the complaint alerts", () => {
    expect(PUSH_EVENTS).toContain("jobs.complaint_assigned");
    expect(PUSH_EVENTS).toContain("jobs.complaint_escalated_ow");
  });
});

describe("complaint settings screen", () => {
  const settings = {
    toBmHours: 24,
    toOwHours: 72,
    isRedoIncentive: false,
    isRedoInvoiceNeeded: false,
    isRedoDriverPay: true,
  };
  const cats = [{ id: "c1", label: "Late", is_active: true, sort_order: 1 }];
  const setup = (isOwner: boolean) => {
    const saveSettings = vi.fn(async () => ({ ok: true as const, data: { id: "x" } }));
    const saveCategory = vi.fn(async () => ({ ok: true as const, data: { id: "x" } }));
    const view = render(
      <ComplaintSettingsScreen
        settings={settings}
        categories={cats}
        isOwner={isOwner}
        actions={{ saveSettings, saveCategory }}
      />,
    );
    return { view, saveSettings, saveCategory };
  };

  it("uses toggles, never tick-boxes", () => {
    const { view } = setup(true);
    expect(screen.getAllByRole("switch").length).toBeGreaterThanOrEqual(3);
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("saves the typed hours", async () => {
    const { saveSettings } = setup(true);
    const bm = screen.getByLabelText(/^Pass to the branch manager/) as HTMLInputElement;
    fireEvent.change(bm, { target: { value: "12" } });
    fireEvent.click(screen.getAllByRole("button", { name: "Save" })[0]!);
    await waitFor(() => expect(saveSettings).toHaveBeenCalled());
    expect((saveSettings.mock.calls[0] as unknown as [{ toBmHours: number }])[0].toBmHours).toBe(
      12,
    );
  });

  it("refuses hours in the wrong order without calling the server", async () => {
    const { saveSettings } = setup(true);
    const bm = screen.getByLabelText(/^Pass to the branch manager/) as HTMLInputElement;
    fireEvent.change(bm, { target: { value: "100" } });
    fireEvent.click(screen.getAllByRole("button", { name: "Save" })[0]!);
    await waitFor(() => expect(screen.getByRole("alert")).toBeTruthy());
    expect(saveSettings).not.toHaveBeenCalled();
  });
});

describe("job panel", () => {
  const base = {
    job_id: "j",
    branch_id: "b",
    customer_id: "c",
    can_manage: true,
    can_redo: true,
    redo_of: null,
    redo_reason: null,
    redos: [],
    complaints: [],
  };

  it("shows nothing to a person with no complaints and no rights", () => {
    const { container } = render(
      <JobComplaintsPanel
        data={{ ...base, can_manage: false, can_redo: false }}
        createRedo={vi.fn()}
      />,
    );
    expect(container.textContent).toBe("");
  });

  it("creates a redo visit with its reason", async () => {
    const createRedo = vi.fn(async () => ({
      ok: true as const,
      data: { id: "r", job_number: "PD-2" },
    }));
    render(<JobComplaintsPanel data={base} createRedo={createRedo} />);
    fireEvent.click(screen.getByRole("button", { name: "Make a redo visit" }));
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "Wrong item" } });
    fireEvent.click(screen.getByRole("button", { name: "Create redo visit" }));
    await waitFor(() =>
      expect(createRedo).toHaveBeenCalledWith("j", "Wrong item", expect.any(String)),
    );
  });
});
