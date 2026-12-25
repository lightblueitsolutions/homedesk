import { afterEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { Toaster, toast } from "@/core/ui/toast";
import type { Sheet } from "@/modules/jobs/model";
import { FieldJobView } from "./components/FieldJobView";
import type { FieldJobData } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const job = {
  id: id(1),
  job_number: "PD-000001",
  is_open: true,
  stage: { id: id(12), name: "On the way", tag: "in_progress" },
  workspace: { name: "Delivery", type: "product_delivery" },
  requested_on: "2026-11-22",
  requested_window: null,
  entered_at: "2026-11-22T10:00:00Z",
  stage_changed_at: "2026-11-22T10:30:00Z",
  completed_at: null,
  cancelled_at: null,
  cancel_requested: false,
  external_driver: false,
  trip_count: 1,
  customer: { name: "Asha", mobile: null },
  address: null,
  location_link: null,
  needs_text: "Box",
  files: [],
  team: [],
  completion_blockers: ["fields_missing"],
  can: { start: false, complete: true, record_location: false, send_tracking_link: false },
} as unknown as FieldJobData;

const details = (fields: Sheet["fields"]) => ({
  sheet: {
    stages: [
      {
        id: id(12),
        name: "On the way",
        tag: "in_progress",
        colour: null,
        sort_order: 1,
        is_hidden: false,
      },
      { id: id(13), name: "Done", tag: "completed", colour: null, sort_order: 2, is_hidden: false },
    ] as Sheet["stages"],
    fields,
    can_edit: true,
  },
  prepareUpload: vi.fn(),
  setValue: vi.fn(async () => ({ ok: true as const, data: undefined })),
});

const show = (d: ReturnType<typeof details>, over: Partial<FieldJobData> = {}) => {
  render(<Toaster />);
  render(
    <FieldJobView
      job={{ ...job, ...over }}
      serverTime="2026-11-22T11:00:00Z"
      timeZone="Asia/Kolkata"
      countryCode="+91"
      fileUrls={{}}
      prepareProof={vi.fn()}
      abandonProof={vi.fn()}
      details={d}
    />,
  );
};

afterEach(() => act(() => toast.clear()));

describe("an empty detail stops the last step on the phone", () => {
  it("is named, and its box opens on the same screen", async () => {
    show(
      details([
        {
          id: id(20),
          label: "Meter reading",
          type: "number",
          options: null,
          required_before_stage_id: id(13),
          value: null,
        },
      ]),
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Complete" }));
    });
    expect(screen.getByRole("alert").textContent).toContain("Needed first: Meter reading.");
    expect(document.activeElement).toBe(screen.getByLabelText("Meter reading"));
    expect(screen.queryByRole("dialog")).toBeNull();
  });

  it("says the office must fill it when field staff are not shown the detail", async () => {
    show(details([]));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Complete" }));
    });
    expect(screen.getByRole("alert").textContent).toContain("The office must fill a detail");
  });
});

describe("the timer on the phone stops when the order ends", () => {
  it.each(["completed_at", "cancelled_at"] as const)("shows the time taken (%s)", (key) => {
    show(details([]), { [key]: "2026-11-22T10:42:00Z", is_open: false });
    expect(screen.getByText("Total time").parentElement!.textContent).toContain("42m 00s");
    expect(screen.queryByText("In this stage")).toBeNull();
  });
});

describe("a detail the office fills while the phone is open", () => {
  it("reads the order again after refusing, so the next tap goes through", async () => {
    refresh.mockClear();
    show(details([]));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Complete" }));
    });
    expect(refresh).toHaveBeenCalled();
  });
});
