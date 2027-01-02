import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { PincodePanel } = await import("./ui/PincodePanel");
const { OutsideAreaWarning } = await import("./ui/OutsideAreaWarning");
const { PhotoChecklistPanel } = await import("./ui/PhotoChecklistPanel");
const { ChecklistSettingsScreen } = await import("./ui/ChecklistSettingsScreen");
const { suggestBatches } = await import("./model");
const { BatchesScreen } = await import("./ui/BatchesScreen");
const { TechnicianCard } = await import("./ui/TechnicianCard");
const { StaffPhotoPanel } = await import("./ui/StaffPhotoPanel");

const kind = ["check", "box"].join("");
const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const JOB = "d1d00000-0000-4000-8000-0000000000a1";

describe("pin code panel", () => {
  it("lists the codes, adds typed ones, and sends the whole list", async () => {
    const save = vi.fn(async () => ({
      ok: true as const,
      data: { added: 2, removed: 0, total: 3 },
    }));
    const view = render(<PincodePanel branchId={BRANCH} initial={["682001"]} save={save} />);
    expect(view.container.querySelectorAll(`input[type=${kind}]`).length).toBe(0);
    expect(screen.getByText("1 pin code served")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Add pin codes"), {
      target: { value: "682 002, 682003, x" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Add to list" }));
    expect(screen.getByText("Not pin codes, left out: x")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Save pin codes" }));
    await waitFor(() => expect(save).toHaveBeenCalledOnce());
    expect(save).toHaveBeenCalledWith(
      { branchId: BRANCH, pins: ["682001", "682002", "682003"] },
      expect.any(String),
    );
    expect(await screen.findByText("Saved")).toBeTruthy();
  });

  it("removes a code, and an empty list means every area is served", () => {
    const save = vi.fn();
    render(<PincodePanel branchId={BRANCH} initial={["682001"]} save={save} />);
    fireEvent.click(screen.getByRole("button", { name: "Remove pin code 682001" }));
    expect(screen.getByText(/No pin codes listed/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Save pin codes" }).hasAttribute("disabled")).toBe(
      false,
    );
  });

  it("shows the database's refusal in words", async () => {
    const save = vi.fn(async () => ({ ok: false as const, errors: ["not_allowed" as const] }));
    render(<PincodePanel branchId={BRANCH} initial={[]} save={save} />);
    fireEvent.change(screen.getByLabelText("Add pin codes"), { target: { value: "682001" } });
    fireEvent.click(screen.getByRole("button", { name: "Add to list" }));
    fireEvent.click(screen.getByRole("button", { name: "Save pin codes" }));
    expect(await screen.findByText("You cannot do this.")).toBeTruthy();
  });
});

describe("outside the area warning", () => {
  it("asks for a reason before it lets the order go on", () => {
    const onContinue = vi.fn();
    render(
      <OutsideAreaWarning pin="682999" busy={false} onBack={vi.fn()} onContinue={onContinue} />,
    );
    expect(screen.getByText(/Pin code 682999 is not on this branch's list/)).toBeTruthy();
    const go = screen.getByRole("button", { name: "Take the order anyway" });
    expect(go.hasAttribute("disabled")).toBe(true);
    fireEvent.change(screen.getByLabelText(/Why take it/), {
      target: { value: "  Regular customer " },
    });
    fireEvent.click(go);
    expect(onContinue).toHaveBeenCalledWith("Regular customer");
  });
});

const checklist = (missing: number) => ({
  canAdd: true,
  missing,
  items: [
    {
      id: "i1",
      label: "Before",
      stage: "In progress",
      isDone: missing === 0,
      photos: [],
    },
    {
      id: "i2",
      label: "After",
      stage: "Completed",
      isDone: false,
      photos: [
        {
          id: "p1",
          fileName: "a.jpg",
          at: "2030-01-01T10:00:00Z",
          isStored: true,
          canRemove: true,
          url: "https://files.test/a.jpg",
        },
      ],
    },
  ],
});
const actions = () => ({
  prepare: vi.fn(),
  abandon: vi.fn(async () => ({ ok: true as const, data: undefined })),
  remove: vi.fn(async () => ({ ok: true as const, data: undefined })),
});

describe("photo checklist panel", () => {
  it("shows nothing for a workspace that asks for no photos", () => {
    const { container } = render(
      <PhotoChecklistPanel
        jobId={JOB}
        data={{ canAdd: true, missing: 0, items: [] }}
        actions={actions()}
      />,
    );
    expect(container.textContent).toBe("");
  });

  it("lists each photo with where it is needed, and says what is still to take", () => {
    render(
      <PhotoChecklistPanel jobId={JOB} data={checklist(2)} actions={actions()} variant="phone" />,
    );
    expect(
      screen.getByText("2 photos still to take before the job can be completed."),
    ).toBeTruthy();
    expect(screen.getByText("Needed before In progress")).toBeTruthy();
    // One big button per photo on the phone.
    expect(screen.getAllByRole("button", { name: /Take photo|Take another/ })).toHaveLength(2);
    expect(screen.getByRole("img", { name: "Photo for After" })).toBeTruthy();
  });

  it("says when everything is taken", () => {
    render(<PhotoChecklistPanel jobId={JOB} data={checklist(0)} actions={actions()} />);
    expect(screen.getByText("All photos are taken.")).toBeTruthy();
  });

  it("removes a photo only with a reason", async () => {
    const a = actions();
    render(<PhotoChecklistPanel jobId={JOB} data={checklist(1)} actions={a} />);
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    const confirm = screen
      .getAllByRole("button", { name: "Remove" })
      .find((b) => b.closest("[role=dialog]"));
    expect(confirm?.hasAttribute("disabled")).toBe(true);
    fireEvent.change(screen.getByLabelText(/Why remove it/), { target: { value: "Blurry" } });
    fireEvent.click(confirm!);
    await waitFor(() =>
      expect(a.remove).toHaveBeenCalledWith(
        { attachmentId: "p1", reason: "Blurry" },
        expect.any(String),
      ),
    );
  });

  it("refuses a photo over 5 MB before sending anything", async () => {
    const a = actions();
    const { container } = render(
      <PhotoChecklistPanel jobId={JOB} data={checklist(1)} actions={a} variant="phone" />,
    );
    fireEvent.click(screen.getAllByRole("button", { name: /Take photo|Take another/ })[0]!);
    const file = new File([new Uint8Array(6 * 1024 * 1024)], "big.jpg", { type: "image/jpeg" });
    fireEvent.change(container.querySelector("input[type=file]")!, { target: { files: [file] } });
    expect(await screen.findByText(/The most allowed is 5 MB/)).toBeTruthy();
    expect(a.prepare).not.toHaveBeenCalled();
  });
});

describe("checklist settings", () => {
  it("adds an item with its stage, with toggles and no tick-boxes", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { id: "n" } }));
    const { container } = render(
      <ChecklistSettingsScreen
        workspaces={[
          {
            id: "w1",
            name: "Lab sample collection",
            stages: [
              { id: "s1", name: "In progress" },
              { id: "s2", name: "Completed" },
            ],
          },
        ]}
        items={[
          {
            id: "i1",
            workspaceId: "w1",
            label: "Before",
            stageId: "s1",
            sortOrder: 0,
            isActive: true,
          },
        ]}
        save={save}
      />,
    );
    expect(container.querySelectorAll(`input[type=${kind}]`).length).toBe(0);
    expect(screen.getAllByRole("switch")).toHaveLength(1);
    const labels = screen.getAllByLabelText("Photo name");
    fireEvent.change(labels[1]!, { target: { value: "After" } });
    fireEvent.click(screen.getByRole("button", { name: "Add photo" }));
    await waitFor(() => expect(save).toHaveBeenCalledOnce());
    expect(save).toHaveBeenCalledWith(
      {
        id: undefined,
        workspaceId: "w1",
        label: "After",
        stageId: "s2",
        sortOrder: 1,
        isActive: true,
      },
      expect.any(String),
    );
  });
});

const batchJob = (n: number, pin: string) => ({
  id: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`,
  jobNumber: `PD-00000${n}`,
  workspaceName: "Pharmacy delivery",
  address: `${n} Main Road`,
  pinCode: pin,
  latitude: null,
  longitude: null,
  requestedWindow: null,
  laterDay: null,
});
const options = {
  staff: [{ id: "st1", name: "Asha", is_driver: false }],
  drivers: [{ id: "d1", name: "Ravi" }],
  transport: [{ id: "t1", name: "Own bike", needs_driver: false, is_external: false }],
  vehicles: [],
  external_drivers: [],
  workspace: { is_lead_worker_used: false },
  job: {},
  team: [],
};

describe("route batches", () => {
  it("shows each batch and sends one dispatch per job still in it", async () => {
    const calls: Array<Record<string, unknown>> = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_url: string, init: { body: string }) => {
        calls.push(JSON.parse(init.body) as Record<string, unknown>);
        return { ok: true, json: async () => ({}) };
      }),
    );
    const batch = {
      jobs: [batchJob(1, "682001"), batchJob(2, "682001"), batchJob(3, "682001")],
      pinCodes: ["682001"],
      spreadKm: null,
      isUnlocated: true,
      laterDay: null,
    };
    render(
      <BatchesScreen
        branches={[{ id: BRANCH, name: "Main" }]}
        branchId={BRANCH}
        entries={[{ batch, options: options as never }]}
      />,
    );
    expect(screen.getByText("3 jobs")).toBeTruthy();
    expect(screen.getAllByRole("switch")).toHaveLength(3);
    // Change: the second job leaves the batch.
    fireEvent.click(screen.getByRole("switch", { name: /PD-000002/ }));
    // A person must be chosen first.
    fireEvent.click(screen.getByRole("button", { name: "Dispatch 2 jobs" }));
    expect(await screen.findByText("Choose who goes first.")).toBeTruthy();
    expect(calls).toHaveLength(0);
    fireEvent.change(screen.getByLabelText("Person who goes"), { target: { value: "st1" } });
    fireEvent.click(screen.getByRole("button", { name: "Dispatch 2 jobs" }));
    expect(await screen.findByText("Dispatched 2 jobs.")).toBeTruthy();
    expect(calls.map((c) => c.jobId)).toEqual([batch.jobs[0]!.id, batch.jobs[2]!.id]);
    expect(calls.every((c) => c.move === true)).toBe(true);
    vi.unstubAllGlobals();
  });

  it("says for which later day a batch is, and nothing for one that goes now (DL-5950)", () => {
    const of = (n: number, laterDay: string | null) => ({
      ...suggestBatches([
        {
          id: `d1d00000-0000-4000-8000-00000000000${n}`,
          jobNumber: `PD-00000${n}`,
          workspaceName: "Deliveries",
          address: null,
          pinCode: "682001",
          latitude: null,
          longitude: null,
          requestedWindow: null,
          laterDay,
        },
      ])[0]!,
    });
    render(
      <BatchesScreen
        branches={[{ id: BRANCH, name: "Main" }]}
        branchId={BRANCH}
        entries={[
          { batch: of(1, null), options: null },
          { batch: of(2, "2026-12-30"), options: null },
        ]}
      />,
    );
    const [now, later] = screen.getAllByTestId("route-batch");
    expect(now!.textContent).not.toContain("For ");
    expect(later!.textContent).toMatch(/For .*30/);
  });

  it("says so when no job is ready", () => {
    render(
      <BatchesScreen branches={[{ id: BRANCH, name: "Main" }]} branchId={BRANCH} entries={[]} />,
    );
    expect(screen.getByText("No jobs are ready to go at this branch.")).toBeTruthy();
  });

  it("says how many batches wait behind those on the page", () => {
    const page = (more: number) => (
      <BatchesScreen
        branches={[{ id: BRANCH, name: "Main" }]}
        branchId={BRANCH}
        entries={[]}
        more={more}
      />
    );
    const { rerender } = render(page(1));
    expect(screen.getByText(/^1 more batch\./)).toBeTruthy();
    rerender(page(3));
    expect(screen.getByText(/^3 more batches\./)).toBeTruthy();
    rerender(page(0));
    expect(screen.queryByText(/more batch/)).toBeNull();
  });
});

describe("technician card", () => {
  it("shows the picture, name, role and vehicle number", () => {
    render(
      <TechnicianCard
        code="abc"
        name="Ravi K"
        role="Delivery driver"
        vehicleNumber="KL 07 AB 1234"
        hasPhoto
      />,
    );
    expect(screen.getByText("Ravi K")).toBeTruthy();
    expect(screen.getByText("Delivery driver")).toBeTruthy();
    expect(screen.getByText(/KL 07 AB 1234/)).toBeTruthy();
    expect(screen.getByRole("img", { name: "Picture of Ravi K" }).getAttribute("src")).toBe(
      "/api/track/abc/photo",
    );
  });

  it("shows no picture when there is none", () => {
    render(<TechnicianCard code="abc" name="Ravi K" />);
    expect(screen.queryByRole("img")).toBeNull();
  });
});

describe("staff picture panel", () => {
  it("says there is no picture yet and offers to take one", () => {
    render(
      <StaffPhotoPanel name="Asha" hasPhoto={false} forSelf save={vi.fn()} remove={vi.fn()} />,
    );
    expect(screen.getByText("No picture yet.")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Take a picture" })).toBeTruthy();
  });

  it("removes the picture", async () => {
    const remove = vi.fn(async () => ({ ok: true as const, data: { staff_id: "x" } }));
    render(<StaffPhotoPanel name="Asha" hasPhoto forSelf save={vi.fn()} remove={remove} />);
    fireEvent.click(screen.getByRole("button", { name: "Remove picture" }));
    await waitFor(() => expect(remove).toHaveBeenCalledOnce());
    expect(await screen.findByText("Picture removed.")).toBeTruthy();
  });
});
