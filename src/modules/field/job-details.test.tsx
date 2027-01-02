import { afterEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { Toaster, toast } from "@/core/ui/toast";
import type { Sheet } from "@/modules/jobs/model";
import { FieldJobView } from "./components/FieldJobView";
import type { FieldJobData } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const photoWaits = vi.fn<(job: string) => Promise<boolean>>(async () => false);
const sendWaiting = vi.fn<(photos: unknown) => Promise<void>>(async () => undefined);
vi.mock("@/modules/offline/sync", () => ({
  photoWaits: (job: string) => photoWaits(job),
  sendWaiting: (photos: unknown) => sendWaiting(photos),
}));

const fitPhoto = vi.fn(async (f: File) => f);
vi.mock("@/core/files/fit-photo", () => ({ fitPhoto: (f: File) => fitPhoto(f) }));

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

const show = (
  d: ReturnType<typeof details>,
  over: Partial<FieldJobData> = {},
  money?: { bill: boolean; tip: boolean },
) => {
  render(<Toaster />);
  render(
    <FieldJobView
      job={{ ...job, ...over }}
      serverTime="2026-11-22T11:00:00Z"
      countryCode="+91"
      fileUrls={{ "t/71.jpg": "https://x.test/71" }}
      prepareProof={vi.fn()}
      abandonProof={vi.fn()}
      details={d}
      money={money}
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

describe("a photo detail on the phone", () => {
  const meter = {
    id: id(20),
    label: "Meter",
    type: "photo" as const,
    options: null,
    required_before_stage_id: id(13),
    value: null,
  };
  const choose = () =>
    act(async () => {
      fireEvent.change(screen.getByLabelText("Meter"), {
        target: { files: [new File(["x"], "m.jpg", { type: "image/jpeg" })] },
      });
    });

  it("says why a photo is refused, saves nothing and can be tried again", async () => {
    const d = details([meter]);
    d.prepareUpload.mockResolvedValue({ ok: false, errors: ["photo_limit"] });
    show(d);
    await choose();
    expect(screen.getByRole("alert").textContent).toContain("up to 5 photos");
    expect(d.setValue).not.toHaveBeenCalled();
    expect((screen.getByLabelText("Meter") as HTMLInputElement).disabled).toBe(false);
    await choose();
    expect(d.prepareUpload).toHaveBeenCalledTimes(2);
  });

  it("can use a photo that is already on the order, but never a proof photo or one without its picture", async () => {
    const d = details([meter]);
    const file = (n: number, purpose: "job_photo" | "proof_of_delivery") => ({
      id: id(n),
      purpose,
      storage_path: `t/${n}.jpg`,
      mime_type: "image/jpeg",
    });
    show(d, {
      files: [file(73, "job_photo"), file(71, "job_photo"), file(72, "proof_of_delivery")] as never,
    });
    const list = screen.getByLabelText("Meter: or use a photo of this order") as HTMLSelectElement;
    expect([...list.options].map((o) => o.text)).toEqual(["Choose a photo", "Photo 2"]);
    // The list and the pictures above it use the same numbers, also after one that broke off.
    const picture = screen.getByRole("img", { name: "Photo 2" });
    expect(picture.closest("a")!.textContent).toBe("2");
    fireEvent.change(list, { target: { value: id(71) } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save" }));
    });
    expect(d.setValue).toHaveBeenCalledWith(
      { jobId: id(1), fieldId: id(20), value: id(71), reason: null },
      expect.any(String),
    );
  });
});

describe("a photo detail on a full order, on the phone", () => {
  it("offers the list alone", () => {
    const files = [71, 72, 73, 74, 75].map((n) => ({
      id: id(n),
      purpose: "job_photo",
      storage_path: `t/${n}.jpg`,
      mime_type: "image/jpeg",
    }));
    show(
      details([
        {
          id: id(20),
          label: "Meter",
          type: "photo",
          options: null,
          required_before_stage_id: id(13),
          value: null,
        },
      ]),
      { files: files as never },
    );
    expect(screen.getByLabelText("Meter").tagName).toBe("SELECT");
    expect(screen.getByText(/has all 5 of its photos/)).toBeTruthy();
  });

  it("says what to do when none of the five has its picture", () => {
    const files = [81, 82, 83, 84, 85].map((n) => ({
      id: id(n),
      purpose: "job_photo",
      storage_path: `t/${n}.jpg`,
      mime_type: "image/jpeg",
    }));
    show(
      details([
        {
          id: id(20),
          label: "Meter",
          type: "photo",
          options: null,
          required_before_stage_id: id(13),
          value: null,
        },
      ]),
      { files: files as never },
    );
    expect(screen.queryByRole("combobox", { name: "Meter" })).toBeNull();
    expect(screen.getByRole("group", { name: "Meter" }).textContent).toContain(
      "none of them opens",
    );
  });

  it("takes a new photo when the five never arrived (DL-6216)", () => {
    const files = [81, 82, 83, 84, 85].map((n) => ({
      id: id(n),
      purpose: "job_photo",
      storage_path: `t/${n}.jpg`,
      mime_type: "image/jpeg",
      is_lost: true,
    }));
    show(
      details([
        {
          id: id(20),
          label: "Meter",
          type: "photo",
          options: null,
          required_before_stage_id: id(13),
          value: null,
        },
      ]),
      { files: files as never },
    );
    expect(screen.getByLabelText("Meter").getAttribute("type")).toBe("file");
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

describe("a proof photo of a phone's own size (DL-6230)", () => {
  const MB = 1024 * 1024;
  const taken = (mb: number) => {
    const f = new File(["x"], "IMG_1.jpg", { type: "image/jpeg" });
    Object.defineProperty(f, "size", { value: mb * MB });
    return f;
  };
  const add = async (answer: unknown, mb: number) => {
    const prepare = vi.fn(async () => answer);
    render(<Toaster />);
    const { container } = render(
      <FieldJobView
        job={
          {
            ...job,
            workspace: { ...job.workspace, proof_of_delivery: "photo" },
            can: { ...job.can, add_proof: true },
          } as never
        }
        serverTime="2026-11-22T11:00:00Z"
        countryCode="+91"
        fileUrls={{}}
        prepareProof={prepare as never}
        abandonProof={vi.fn()}
      />,
    );
    await act(async () => {
      fireEvent.change(container.querySelector("input[type=file]")!, {
        target: { files: [taken(mb)] },
      });
    });
    return prepare;
  };

  it("is made smaller before it is sent", async () => {
    fitPhoto.mockResolvedValueOnce(taken(0.8));
    const prepare = await add({ ok: false, errors: ["failed"] }, 9);
    expect(prepare).toHaveBeenCalledWith(
      expect.objectContaining({ size: 0.8 * MB, purpose: "proof_of_delivery" }),
      expect.any(String),
    );
  });

  it("is refused with the reason, not with the connection", async () => {
    await add({ ok: false, errors: ["file_too_big"] }, 9);
    expect(screen.getByText(/larger than allowed/)).toBeTruthy();
    expect(screen.queryByText(/Check your connection/)).toBeNull();
  });
});

describe("a proof photo that still waits on the phone (DL-6217)", () => {
  const over = {
    completion_blockers: ["proof_needed"],
    files: [
      {
        id: id(80),
        purpose: "proof_of_delivery",
        storage_path: "t/80.jpg",
        mime_type: "",
        has_arrived: false,
      },
    ],
    workspace: { name: "Delivery", type: "product_delivery", proof_of_delivery: "photo" },
    can: { ...job.can, add_proof: true },
  } as unknown as Partial<FieldJobData>;
  const press = () =>
    act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Complete" }));
    });

  it("is said in words, sent on the way to Complete, and only then the finish step opens", async () => {
    photoWaits.mockResolvedValueOnce(true).mockResolvedValue(false);
    show(details([]), over);
    expect(await screen.findByText(/still on this phone\. It is sent first/)).toBeTruthy();
    // A record without its picture is not counted as a proof photo.
    expect(screen.getByRole("button", { name: "Add proof photo" })).toBeTruthy();
    await press();
    expect(sendWaiting).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("dialog")).toBeTruthy();
  });

  it("keeps the finish step closed while the photo cannot be sent", async () => {
    photoWaits.mockResolvedValue(true);
    show(details([]), over);
    await screen.findByText(/still on this phone\. It is sent first/);
    await press();
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(screen.getByRole("alert").textContent).toContain("still on this phone");
    photoWaits.mockResolvedValue(false);
  });

  it.each([
    ["another photo has arrived", { completion_blockers: [] }],
    ["a note is enough", { workspace: { ...over.workspace, proof_of_delivery: "photo_or_note" } }],
  ])("keeps nobody at the door when %s", async (_why, more) => {
    photoWaits.mockResolvedValue(true);
    show(details([]), { ...over, ...more } as never);
    await act(async () => undefined);
    await press();
    expect(sendWaiting).toHaveBeenCalled();
    expect(screen.getByRole("dialog")).toBeTruthy();
    photoWaits.mockResolvedValue(false);
  });
});

describe("what the phone says about a number, a link and money (DL-6238, DL-6239)", () => {
  it("tells a customer without a number from a number the company keeps back", () => {
    show(details([]), { contact_sharing: true });
    expect(screen.getByText("No phone number is saved for this customer.")).toBeTruthy();
    expect(screen.queryByText(/does not share the customer's number/)).toBeNull();
  });

  it("says when the company keeps the number back", () => {
    show(details([]), { contact_sharing: false });
    expect(screen.getByText(/does not share the customer's number/)).toBeTruthy();
  });

  it("gives the tracking link to copy when there is no WhatsApp number to send it to", async () => {
    const url = "https://x.test/t/abc";
    const writeText = vi.fn(async () => undefined);
    vi.stubGlobal("navigator", { ...navigator, clipboard: { writeText } });
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => Response.json({ ok: true, url, whatsappNumber: null, message: null })),
    );
    show(details([]), {
      contact_sharing: true,
      can: { ...job.can, send_link: true },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Send tracking link" }));
    });
    expect(screen.getByText(url)).toBeTruthy();
    expect(screen.queryByText(/WhatsApp opens with the message/)).toBeNull();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Copy link" }));
    });
    expect(writeText).toHaveBeenCalledWith(url);
    vi.unstubAllGlobals();
  });

  it("offers the bill and a tip only to a person who may open them", () => {
    show(details([]));
    expect(screen.queryByRole("link", { name: "Bill and payment" })).toBeNull();
    expect(screen.queryByRole("link", { name: /tip/i })).toBeNull();
    show(details([]), {}, { bill: true, tip: true });
    expect(screen.getByRole("link", { name: "Bill and payment" })).toBeTruthy();
    expect(screen.getByRole("link", { name: /tip/i })).toBeTruthy();
  });
});
