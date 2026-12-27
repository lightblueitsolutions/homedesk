import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const { nextStatuses, hoursProblems, hoursOf, escalationLevel, complaintErrorKeys } =
  await import("./model");
const { ComplaintSettingsScreen } = await import("./ui/ComplaintSettingsScreen");
const { JobComplaintsPanel } = await import("./ui/JobComplaintsPanel");
const { NewComplaintScreen } = await import("./ui/NewComplaintScreen");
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

describe("the order a complaint is about (P3-117)", () => {
  const options = (staff: string) => ({
    categories: [{ id: "c1", label: "Late" }],
    staff: [{ id: staff, name: `Person ${staff}` }],
    default_staff_id: staff,
  });
  const orders = [
    {
      id: "j1",
      job_number: "PD-000001",
      branch_id: "b2",
      workspace_name: "Pharmacy",
      created_at: "2026-12-20T05:00:00Z",
    },
    {
      id: "j2",
      job_number: "LS-000002",
      branch_id: "b1",
      workspace_name: "Lab",
      created_at: "2026-12-19T05:00:00Z",
    },
  ];
  const setup = (over: Partial<Parameters<typeof NewComplaintScreen>[0]> = {}) => {
    const submit = vi.fn(async () => ({
      ok: true as const,
      data: { id: "x", complaint_number: "C-1" },
    }));
    const customerOrders = vi.fn(async () => orders);
    render(
      <NewComplaintScreen
        context={{
          customer: { id: "k1", name: "Asha Example", mobile: null },
          job: null,
          ratingId: null,
        }}
        branches={[
          { id: "b1", name: "Main" },
          { id: "b2", name: "Child" },
        ]}
        initialBranchId="b1"
        initialOptions={options("s1") as never}
        optionsFor={vi.fn(async (b: string) => options(b === "b2" ? "s2" : "s1") as never)}
        searchCustomers={vi.fn(async () => [])}
        customerOrders={customerOrders}
        submit={submit}
        photoActions={{ prepare: vi.fn(), abandon: vi.fn() }}
        {...over}
      />,
    );
    return { submit, customerOrders };
  };
  const save = async () => {
    fireEvent.change(screen.getByLabelText(/What happened/), { target: { value: "It was late" } });
    fireEvent.click(screen.getByRole("button", { name: "Save complaint" }));
  };

  it("asks for the lists once more when they did not come, and the button works every time", async () => {
    const optionsFor = vi
      .fn()
      .mockRejectedValueOnce(new TypeError("Failed to fetch"))
      .mockRejectedValueOnce(new TypeError("Failed to fetch"))
      .mockResolvedValue(options("s1"));
    setup({ initialOptions: null, optionsFor: optionsFor as never });
    // The page came without its lists: it asks by itself once.
    await waitFor(() => expect(optionsFor).toHaveBeenCalledTimes(1));
    const again = () => screen.getByRole("button", { name: "Try again" });
    await waitFor(() => expect((again() as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(again());
    await waitFor(() => expect(optionsFor).toHaveBeenCalledTimes(2));
    await waitFor(() => expect((again() as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(again());
    await waitFor(() => expect(screen.queryByRole("button", { name: "Try again" })).toBeNull());
    expect((screen.getByLabelText(/Looked after by/) as HTMLSelectElement).value).toBe("s1");
  });

  it("lists the customer's orders; the chosen one goes along and decides the location", async () => {
    const { submit, customerOrders } = setup();
    const list = (await screen.findByLabelText(/^Job/)) as HTMLSelectElement;
    expect(customerOrders).toHaveBeenCalledWith("k1");
    expect([...list.options].map((o) => o.textContent)).toEqual([
      "Not about one job",
      "PD-000001 · Pharmacy · 20 Dec 2026",
      "LS-000002 · Lab · 19 Dec 2026",
    ]);
    fireEvent.change(list, { target: { value: "j1" } });
    await waitFor(() =>
      expect((screen.getByLabelText(/Looked after by/) as HTMLSelectElement).value).toBe("s2"),
    );
    // The order says where it happened.
    expect(screen.queryByRole("combobox", { name: /Location|Branch/ })).toBeNull();
    await save();
    await waitFor(() =>
      expect(submit).toHaveBeenCalledWith(
        expect.objectContaining({
          jobId: "j1",
          branchId: null,
          customerId: "k1",
          assignedStaffId: "s2",
        }),
      ),
    );
  });

  it("can be left open, and shows no list for a customer without orders", async () => {
    const { submit } = setup({ customerOrders: vi.fn(async () => []) });
    await waitFor(() => expect(screen.queryByLabelText(/^Job/)).toBeNull());
    await save();
    await waitFor(() =>
      expect(submit).toHaveBeenCalledWith(expect.objectContaining({ jobId: null, branchId: "b1" })),
    );
  });
});
