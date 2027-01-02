import { setBrowserPhoneMask } from "@/core/phone/mask";
import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { afterEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { Toaster, toast } from "@/core/ui/toast";
import { JobSheetScreen } from "./components/JobSheetScreen";
import { missingFields, type Sheet, type SheetField, type SheetStage } from "./model";

vi.mock("@/core/files/send-to-ticket", () => ({ sendFile: async () => "arrived" }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const stage = (n: number, name: string, tag: SheetStage["tag"], is_hidden = false) => ({
  id: id(n),
  name,
  tag,
  colour: null,
  sort_order: n,
  is_hidden,
});
const field = (n: number, over: Partial<SheetField>): SheetField => ({
  id: id(n),
  label: `Detail ${n}`,
  type: "text",
  options: null,
  required_before_stage_id: null,
  value: null,
  ...over,
});
const sheet = (over: Partial<Sheet> = {}, job: Partial<Sheet["job"]> = {}): Sheet =>
  ({
    job: {
      id: id(1),
      job_number: "PD-000001",
      branch_id: id(90),
      workspace_id: id(70),
      customer_id: id(80),
      stage_id: id(10),
      is_pending_lead: false,
      is_number_pending: false,
      is_deferred: false,
      defer_reason: null,
      call_back_on: null,
      trip_id: null,
      order_source: "phone",
      requested_on: "2026-11-22",
      requested_window: null,
      needs_text: "Box",
      created_at: "2026-11-22T10:00:00Z",
      stage_changed_at: "2026-11-22T10:30:00Z",
      cancel_requested_at: null,
      cancel_reason: null,
      cancel_reason_text: null,
      cancelled_at: null,
      completed_at: null,
      verification_decision: null,
      person_id: null,
      location_kind: "none",
      location_link: null,
      driver_staff_id: null,
      external_driver_id: null,
      transport_option_id: null,
      ...job,
    },
    person: null,
    people: [],
    cancel_category: null,
    external_driver: null,
    workspace: {
      id: id(70),
      name: "Delivery",
      type: "product_delivery",
      proof_of_delivery: "none",
      is_team_allowed: false,
      is_lead_worker_used: false,
    },
    branch_name: "Main",
    customer: { id: id(80), name: "Asha", mobile: "+919847012345", status: "active" },
    address: null,
    stages: [
      stage(10, "New", "new"),
      stage(11, "Packing", "ready"),
      stage(12, "Sent out", "dispatched"),
      stage(14, "Done", "completed"),
    ],
    history: [],
    team: [],
    fields: [],
    files: [],
    trip_jobs: [],
    completion_blockers: [],
    can_edit: true,
    ...over,
  }) as Sheet;

const ok = vi.fn(async () => ({ ok: true as const, data: undefined }));
const show = (s: Sheet, over: Partial<React.ComponentProps<typeof JobSheetScreen>> = {}) => {
  render(<Toaster />);
  return render(page(s, over));
};
const page = (s: Sheet, over: Partial<React.ComponentProps<typeof JobSheetScreen>> = {}) => (
  <JobSheetScreen
    sheet={s}
    serverTime="2026-11-23T10:00:00Z"
    created={0}
    can={{ move: true, cancel: true, approveCancel: false, verify: false, dispatch: true }}
    actions={actionsOf()}
    {...over}
  />
);

afterEach(() => {
  act(() => toast.clear());
  window.location.hash = "";
});

it("names every part of the order page in words (DL-5947)", () => {
  show(sheet());
  const names = screen.getAllByRole("heading", { level: 2 }).map((h) => h.textContent);
  expect(names).toEqual(["Stage", "Customer", "Request", "Photos", "History"]);
});

describe("calling the customer from the order (DL-5248)", () => {
  afterEach(() => setBrowserPhoneMask(false));

  it("shows the number and calls it", () => {
    show(sheet());
    const call = screen.getByRole("link", { name: "Call Asha on +91 98470 12345" });
    expect(call.getAttribute("href")).toBe("tel:+919847012345");
  });

  it("still calls the full number when the company hides numbers on screen", () => {
    setBrowserPhoneMask(true);
    const { container } = show(sheet());
    const call = screen.getByRole("link", { name: "Call Asha on •••• 2345" });
    expect(call.getAttribute("href")).toBe("tel:+919847012345");
    expect(container.textContent).not.toContain("98470");
  });

  it("offers no call for a customer without a number", () => {
    const { container } = show(
      sheet({ customer: { id: id(80), name: "Asha", mobile: null, status: "active" } }),
    );
    expect(container.querySelector('a[href^="tel:"]')).toBeNull();
  });
});

describe("Open map on the order page (DL-5938)", () => {
  const address = {
    id: id(81),
    address_text: "12 Lake Road, Kochi",
    landmark: "Blue gate",
    pin_code: "682020",
    map_link: null,
    latitude: null,
    longitude: null,
    location_source: null,
  };
  const link = "https://maps.app.goo.gl/given";
  const words = `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent("12 Lake Road, Kochi, 682020")}`;
  const maps = () =>
    screen.getAllByRole("link", { name: "Open map" }).map((a) => a.getAttribute("href"));

  it("opens a typed address by its words", () => {
    show(sheet({ address }, { location_kind: "typed" }));
    expect(maps()).toEqual([words]);
    expect(screen.getByRole("link", { name: "Open map" }).getAttribute("rel")).toContain(
      "noopener",
    );
  });

  it("opens the exact place when the address has one", () => {
    show(
      sheet(
        {
          address: {
            ...address,
            latitude: 9.98,
            longitude: 76.28,
            location_source: "customer_link",
          },
        },
        { location_kind: "typed" },
      ),
    );
    expect(maps()[0]).toContain("query=9.98%2C76.28");
  });

  it("the middle of the PIN code area is no exact place: the words are used", () => {
    show(
      sheet({
        address: {
          ...address,
          latitude: 9.98,
          longitude: 76.28,
          location_source: "pincode_centre",
        },
      }),
    );
    expect(maps()).toEqual([words]);
  });

  it("the map link of the address comes before its words", () => {
    show(sheet({ address: { ...address, map_link: link } }, { location_kind: "typed" }));
    expect(maps()).toEqual([link]);
  });

  it("shows one link when the first entry gave a map link", () => {
    show(sheet({ address }, { location_kind: "map_link", location_link: link }));
    expect(maps()).toEqual([link]);
  });

  it("shows none without an address", () => {
    show(sheet());
    expect(screen.queryByRole("link", { name: "Open map" })).toBeNull();
  });
});

describe("one Dispatch action (it always needs a person)", () => {
  it("opens the dispatch panel and never offers a move to the dispatched stage", () => {
    show(sheet());
    expect(screen.queryByRole("button", { name: "Move to Sent out" })).toBeNull();
    const links = screen.getAllByRole("link", { name: "Dispatch" });
    expect(links).toHaveLength(1);
    expect(links[0]!.getAttribute("href")).toBe(`/jobs/${id(1)}/dispatch`);
    expect(screen.getByRole("button", { name: "Move to Packing" })).toBeTruthy();
  });

  const crew = [{ staff_id: id(60), role: "assigned", is_lead_worker: false, name: "Anu" }];

  it("keeps the order that holds up the trip on the page, with a button to open it", async () => {
    const move = vi.fn(async () => ({
      ok: false as const,
      errors: ["fields_missing" as const],
      heldUpBy: { id: id(77), number: "LS-000002" },
    }));
    show(sheet({ team: crew }, { transport_option_id: id(61) }), {
      actions: { ...actionsOf(), move },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Dispatch" }));
    });
    expect(screen.getByRole("alert").textContent).toMatch(/^LS-000002 cannot leave yet/);
    expect(screen.getByRole("link", { name: "Open LS-000002" }).getAttribute("href")).toBe(
      `/jobs/${id(77)}`,
    );
  });

  it("says where an order came from when it could not be linked (DL-603)", () => {
    const back = `/leads/${id(5)}?unlinked=lead_closed&job=${id(1)}`;
    show(sheet(), { unlinked: back });
    expect(screen.getByRole("link", { name: "See why" }).getAttribute("href")).toBe(back);
  });

  it("is one tap when the person and the transport are already chosen, as on a trip", async () => {
    const move = vi.fn(async () => ({ ok: true as const, data: undefined }));
    show(sheet({ team: crew }, { transport_option_id: id(61) }), {
      actions: { ...actionsOf(), move },
    });
    expect(screen.queryByRole("link", { name: "Dispatch" })).toBeNull();
    expect(screen.getByRole("link", { name: "Change staff" }).getAttribute("href")).toBe(
      `/jobs/${id(1)}/dispatch`,
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Dispatch" }));
    });
    expect(move).toHaveBeenCalledWith(
      { jobId: id(1), stageId: id(12), reason: null },
      expect.any(String),
    );
  });

  it("keeps the plain move to a later stage of the same kind", () => {
    const stages = [...sheet().stages, stage(13, "At door", "dispatched")];
    const { unmount } = show(sheet({ stages }));
    expect(screen.getAllByRole("link", { name: "Dispatch" })).toHaveLength(1);
    expect(screen.queryByRole("button", { name: "Move to At door" })).toBeNull();
    unmount();
    show(sheet({ stages, team: crew }, { stage_id: id(12), transport_option_id: id(61) }));
    expect(screen.getByRole("button", { name: "Move to At door" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Dispatch" })).toBeNull();
    expect(screen.getAllByRole("link", { name: "Change staff" })).toHaveLength(1);
  });

  it("is not offered to someone who may not dispatch", () => {
    show(sheet(), {
      can: { move: true, cancel: true, approveCancel: false, verify: false, dispatch: false },
    });
    expect(screen.queryByRole("link", { name: "Dispatch" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Move to Sent out" })).toBeNull();
  });
});

describe("an order on hold keeps its place (DL-5948)", () => {
  const stages = [...sheet().stages, stage(90, "Waiting", "on_hold")];
  const move = vi.fn(async () => ({ ok: true as const, data: undefined }));
  const held = (from: number) =>
    show(
      { ...sheet({ stages }, { stage_id: id(90) }), held_from_stage_id: id(from) },
      { actions: { ...actionsOf(), move } },
    );

  it("goes back to where it was held with the first button", async () => {
    held(11);
    const back = screen.getByRole("button", { name: "Back to Packing" });
    expect(back.className).toContain("primary");
    // It has not left yet, so the way on is still the dispatch panel.
    expect(screen.getByRole("link", { name: "Dispatch" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Put on hold" })).toBeNull();
    await act(async () => {
      fireEvent.click(back);
    });
    expect(move).toHaveBeenCalledWith(
      { jobId: id(1), stageId: id(11), reason: null },
      expect.any(String),
    );
  });

  it("goes on after it had left, also for someone who may not dispatch", () => {
    show(
      { ...sheet({ stages }, { stage_id: id(90) }), held_from_stage_id: id(12) },
      { can: { move: true, cancel: true, approveCancel: false, verify: false, dispatch: false } },
    );
    expect(screen.getByRole("button", { name: "Back to Sent out" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Dispatch" })).toBeNull();
  });
});

describe("what was not saved with a new order (DL-5952)", () => {
  it("is one readable sentence, with what to do about each", () => {
    show(sheet(), { created: 1, missed: ["slot", "location", "area"] });
    expect(screen.getByRole("alert").textContent).toContain(
      "the time slot (choose another), the location link (send a new one) and the reason for going outside the area (write it in a note)",
    );
  });
});

describe("the words of a decision fit what the order keeps (DL-5952)", () => {
  it("takes 300 letters for a rejection and for a note with the approval", () => {
    const s = sheet({}, { stage_id: id(70) });
    show(
      { ...s, stages: [...s.stages, stage(70, "Checking", "verification")] },
      { can: { move: true, cancel: true, approveCancel: false, verify: true, dispatch: true } },
    );
    const box = (el: HTMLElement) => (el as HTMLInputElement).maxLength;
    expect(screen.getAllByRole("textbox").map(box)).toContain(300);
    expect(screen.getAllByRole("textbox").map(box)).not.toContain(500);
    fireEvent.click(screen.getByRole("button", { name: "Reject" }));
    expect(within(screen.getByRole("dialog")).getAllByRole("textbox").map(box)).toEqual([300]);
  });
});

describe("the timer stops when the order ends", () => {
  // The page is opened a day later (serverTime above); the order took 42 minutes.
  const end = "2026-11-22T10:42:00Z";

  it("shows how long a completed order took", () => {
    show(sheet({}, { stage_id: id(14), completed_at: end, stage_changed_at: end }));
    expect(screen.getByText("Total time").parentElement!.textContent).toContain("42m 00s");
    expect(screen.queryByText("Since entry")).toBeNull();
    expect(screen.queryByText("In this stage")).toBeNull();
  });

  it("does the same for a cancelled order", () => {
    show(sheet({}, { cancelled_at: end, stage_changed_at: end }));
    expect(screen.getByText("Total time").parentElement!.textContent).toContain("42m 00s");
  });

  it("keeps both timers running while the order is open", () => {
    show(sheet());
    expect(screen.getByText("Since entry").parentElement!.textContent).toContain("1d 00h 00m");
    expect(screen.getByText("In this stage").parentElement!.textContent).toContain("23h 30m 00s");
  });
});

describe("an order read again while its page is open", () => {
  const weight = (value: unknown) =>
    sheet({
      fields: [field(20, { label: "Weight", type: "number", value } as Partial<SheetField>)],
    });
  const box = () => screen.getByLabelText("Weight") as HTMLInputElement;
  const reread = (first: unknown, then: unknown, type?: string) => {
    const { rerender } = render(page(weight(first)));
    if (type !== undefined) fireEvent.change(box(), { target: { value: type } });
    rerender(page(weight(then)));
  };

  it("shows the value the office filled, and does not ask why it is being cleared", () => {
    reread(null, 12);
    expect(box().value).toBe("12");
    expect(screen.queryByText("Why is this being cleared?")).toBeNull();
    expect(screen.queryByRole("button", { name: "Save" })).toBeNull();
  });

  it("keeps what the person is typing", () => {
    reread(null, 12, "15");
    expect(box().value).toBe("15");
    expect(screen.getByRole("button", { name: "Save" })).toBeTruthy();
  });

  it("settles on the saved value after the person's own save", () => {
    reread(null, 12, "12.0");
    expect(box().value).toBe("12");
    expect(screen.queryByRole("button", { name: "Save" })).toBeNull();
  });
});

describe("a detail that holds a photo", () => {
  const photo = (value: string | null) =>
    sheet({
      fields: [
        field(20, { label: "Meter", type: "photo", value, required_before_stage_id: id(11) }),
      ],
      files: value
        ? ([
            { id: value, purpose: "job_photo", file_name: "m.jpg", storage_path: "t/m.jpg" },
          ] as never)
        : [],
    });
  const file = new File(["x"], "m.jpg", { type: "image/jpeg" });
  const choose = (chosen = file) =>
    act(async () => {
      fireEvent.change(screen.getByLabelText("Meter"), { target: { files: [chosen] } });
    });

  it("sends the photo to the order, then saves it as the detail", async () => {
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://x.test");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "k");
    const prepareUpload = vi.fn(async () => ({
      ok: true as const,
      data: { attachmentId: id(77), path: "p", token: "t" },
    }));
    const setValue = vi.fn(async () => ({ ok: true as const, data: undefined }));
    show(photo(null), { actions: { ...actionsOf(), prepareUpload, setValue } });
    expect(screen.getByText("No photo yet")).toBeTruthy();
    await choose();
    expect(prepareUpload).toHaveBeenCalledWith(
      expect.objectContaining({ jobId: id(1), purpose: "job_photo", fileName: "m.jpg" }),
      expect.any(String),
    );
    expect(setValue).toHaveBeenCalledWith(
      { jobId: id(1), fieldId: id(20), value: id(77), reason: null },
      expect.any(String),
    );
    vi.unstubAllEnvs();
  });

  it("saves nothing when the photo is refused, and says why", async () => {
    const prepareUpload = vi.fn(async () => ({
      ok: false as const,
      errors: ["photo_limit" as const],
    }));
    const setValue = vi.fn();
    show(photo(null), { actions: { ...actionsOf(), prepareUpload, setValue } });
    await choose();
    expect(setValue).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toContain("up to 5 photos");
  });

  it("takes the photo off again when the detail is refused, but not when the answer got lost", async () => {
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://x.test");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "k");
    const prepareUpload = vi.fn(async () => ({
      ok: true as const,
      data: { attachmentId: id(77), path: "p", token: "t" },
    }));
    const abandonUpload = vi.fn(async () => ({ ok: true as const, data: undefined }));
    const setValue = vi
      .fn()
      .mockResolvedValueOnce({ ok: false, errors: ["failed"] })
      .mockResolvedValueOnce({ ok: false, errors: ["edit_closed"] });
    show(photo(null), { actions: { ...actionsOf(), prepareUpload, abandonUpload, setValue } });
    await choose();
    expect(abandonUpload).not.toHaveBeenCalled();
    await choose();
    expect(setValue).toHaveBeenCalledTimes(2);
    expect(abandonUpload).toHaveBeenCalledWith(id(77), expect.any(String));
    vi.unstubAllEnvs();
  });

  it("says the size and type limits before anything is sent", async () => {
    const prepareUpload = vi.fn();
    show(photo(null), { actions: { ...actionsOf(), prepareUpload } });
    expect(screen.getByLabelText("Meter").closest(".jobs-field")!.textContent).toContain(
      "up to 5 MB",
    );
    const big = new File(["x"], "big.jpg", { type: "image/jpeg" });
    Object.defineProperty(big, "size", { value: 5 * 1024 * 1024 + 1 });
    await choose(big);
    expect(screen.getByRole("alert").textContent).toContain("larger than allowed");
    await choose(new File(["x"], "m.pdf", { type: "application/pdf" }));
    expect(screen.getByText(/Choose a photo/)).toBeTruthy();
    expect(prepareUpload).not.toHaveBeenCalled();
  });

  it("can use a photo that is already on the order, also when no more fit", async () => {
    const files = [1, 2, 3, 4, 5].map((n) => ({
      id: id(70 + n),
      purpose: "job_photo",
      file_name: `m${n}.jpg`,
      storage_path: `t/m${n}.jpg`,
    }));
    const setValue = vi.fn(async () => ({ ok: true as const, data: undefined }));
    const prepareUpload = vi.fn();
    const fileLink = vi
      .fn<(path: string) => Promise<string | null>>()
      .mockResolvedValueOnce(null)
      .mockResolvedValue("https://x.test/m");
    show(
      {
        ...photo(null),
        files: [...files, { ...files[0], id: id(80), purpose: "verification_photo" }] as never,
      },
      { actions: { ...actionsOf(), prepareUpload, setValue, fileLink } },
    );
    // The order is full: the detail's own box is the list, so "Needed first" opens something usable.
    const list = screen.getByLabelText("Meter") as HTMLSelectElement;
    expect(list.tagName).toBe("SELECT");
    expect([...list.options].map((o) => o.text)).toEqual([
      "Choose a photo",
      "Photo 1, m1.jpg",
      "Photo 2, m2.jpg",
      "Photo 3, m3.jpg",
      "Photo 4, m4.jpg",
      "Photo 5, m5.jpg",
    ]);
    expect(list.closest(".jobs-field")!.textContent).toContain("has all 5 of its photos");
    // Moving through the list saves nothing yet.
    fireEvent.change(list, { target: { value: id(72) } });
    fireEvent.change(list, { target: { value: id(73) } });
    const save = () =>
      act(async () => {
        fireEvent.click(
          within(list.closest(".jobs-field") as HTMLElement).getByRole("button", { name: "Save" }),
        );
      });
    // The first try finds no picture behind the photo.
    await save();
    expect(setValue).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toContain("could not be opened");
    await save();
    expect(fileLink).toHaveBeenCalledWith("t/m3.jpg");
    expect(setValue).toHaveBeenCalledWith(
      { jobId: id(1), fieldId: id(20), value: id(73), reason: null },
      expect.any(String),
    );
    expect(prepareUpload).not.toHaveBeenCalled();
  });

  it("offers the photos beside the file box while there is room, and no list without photos", () => {
    show(photo(id(77)));
    expect((screen.getByLabelText("Meter") as HTMLInputElement).type).toBe("file");
    expect(
      (screen.getByLabelText("Meter: or use a photo of this order") as HTMLSelectElement).value,
    ).toBe(id(77));
    act(() => document.body.replaceChildren());
    show(photo(null));
    expect(screen.queryByLabelText("Meter: or use a photo of this order")).toBeNull();
  });

  it("forgets a choice in the list when a new photo is taken, so Save cannot put the old one back", async () => {
    const other = {
      id: id(72),
      purpose: "job_photo",
      file_name: "m2.jpg",
      storage_path: "t/m2.jpg",
    };
    show({ ...photo(null), files: [other] as never });
    const list = screen.getByLabelText("Meter: or use a photo of this order") as HTMLSelectElement;
    fireEvent.change(list, { target: { value: id(72) } });
    const box = list.closest(".jobs-fields") as HTMLElement;
    expect(within(box).getByRole("button", { name: "Save" })).toBeTruthy();
    await act(async () => {
      fireEvent.change(screen.getByLabelText("Meter"), {
        target: { files: [new File(["x"], "m.jpg", { type: "image/jpeg" })] },
      });
    });
    expect(list.value).toBe("");
    expect(within(box).queryByRole("button", { name: "Save" })).toBeNull();
  });

  it("opens the saved photo", async () => {
    const fileLink = vi.fn(async () => null);
    show(photo(id(77)), { actions: { ...actionsOf(), fileLink } });
    const box = screen.getByText("Photo added").parentElement!;
    fireEvent.click(within(box).getByRole("button", { name: "View" }));
    expect(fileLink).toHaveBeenCalledWith("t/m.jpg");
  });
});

describe("a missing detail is named and its box opens", () => {
  const s = sheet({
    fields: [
      field(20, { label: "Weight", type: "number", required_before_stage_id: id(11) }),
      field(21, { label: "Slot", required_before_stage_id: id(14) }),
    ],
    completion_blockers: ["fields_missing"],
  });
  const refuse = vi.fn(async () => ({ ok: false as const, errors: ["fields_missing" as const] }));

  it("names what is missing for the stage that was tapped, and puts the cursor in the box", async () => {
    show(s, { actions: { ...actionsOf(), move: refuse } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Move to Packing" }));
    });
    expect(screen.getByRole("alert").textContent).toContain("Needed first: Weight.");
    expect(document.activeElement).toBe(screen.getByLabelText("Weight"));
    expect(screen.getByText("Needed for the next step.")).toBeTruthy();
  });

  it("names every detail the order still needs in the list before completing", () => {
    show(s);
    expect(screen.getByText("Needed first: Weight, Slot.")).toBeTruthy();
  });

  it("opens the box when the page is opened at it", () => {
    window.location.hash = `#job-field-${id(21)}`;
    show(s);
    expect(document.activeElement).toBe(screen.getByLabelText("Slot"));
  });

  it("follows the database's rule: filled details, later stages and hidden stages ask nothing", () => {
    const x = sheet({
      stages: [...sheet().stages, stage(13, "Old", "in_progress", true)],
      fields: [
        field(20, { required_before_stage_id: id(11), value: false, type: "toggle" }),
        field(21, { required_before_stage_id: id(11), value: 0, type: "number" }),
        field(22, { required_before_stage_id: id(11), value: "  " }),
        field(23, { required_before_stage_id: id(14) }),
        field(24, { required_before_stage_id: id(13) }),
        field(25, {}),
      ],
    });
    expect(missingFields(x, id(12)).map((f) => f.id)).toEqual([id(22)]);
    expect(missingFields(x, id(14)).map((f) => f.id)).toEqual([id(22), id(23)]);
  });
});

function actionsOf() {
  return {
    confirm: ok,
    move: ok,
    cancel: ok,
    decideCancel: ok,
    decideVerification: ok,
    setMobile: ok,
    setValue: ok,
    prepareUpload: vi.fn(),
    abandonUpload: ok,
    fileLink: vi.fn(),
  };
}

describe("dates on the order page", () => {
  it("follow the company's own zone, clock and date style (DL-5410)", () => {
    const s = sheet({
      history: [{ event: "job_created", at: "2026-11-23T20:05:00Z" }] as never,
      job: {
        ...sheet().job,
        requested_on: "2026-11-24",
        is_deferred: true,
        call_back_on: "2026-11-25",
      },
    });
    const settings = {
      ...FALLBACK_REGIONAL,
      timeZone: "Europe/Berlin",
      dateFormat: "DD.MM.YYYY",
      timeFormat: "24h",
    } as const;
    render(<RegionalProvider settings={settings}>{page(s)}</RegionalProvider>);
    expect(screen.getByText("23.11.2026, 21:05")).toBeTruthy();
    expect(screen.getByText(/^24\.11\.2026/)).toBeTruthy();
    expect(screen.getByText("25.11.2026")).toBeTruthy();
  });
});

describe("Edit request (DL-5419)", () => {
  const request = () => ({
    today: "2026-11-23",
    addresses: [],
    save: vi.fn(async () => ({ ok: true as const, data: undefined })),
  });
  it("saves the change with the order, and is not offered when the order can no longer be edited", async () => {
    const r = request();
    const view = show(sheet(), { request: r });
    fireEvent.click(screen.getByRole("button", { name: "Edit request" }));
    fireEvent.change(screen.getByLabelText(/^What is needed/), { target: { value: "Two boxes" } });
    await act(async () => {
      fireEvent.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Save" }));
    });
    expect(r.save).toHaveBeenCalledWith(
      {
        jobId: id(1),
        needsText: "Two boxes",
        seen: expect.objectContaining({ addressId: null, window: null }),
      },
      expect.any(String),
    );
    // The order has an address this person may not see: the window does not say that it has none.
    const hidden = sheet();
    view.rerender(
      page({ ...hidden, address: null, job: { ...hidden.job, address_id: id(5) } }, { request: r }),
    );
    fireEvent.click(screen.getByRole("button", { name: "Edit request" }));
    expect(screen.queryByRole("combobox", { name: "Address" })).toBeNull();
    view.rerender(page(sheet({ can_edit: false }), { request: r }));
    expect(screen.queryByRole("button", { name: "Edit request" })).toBeNull();
  });
});

describe("what the order page tells the people handling it (M4B)", () => {
  const extras = {
    flags: [{ flag_type_id: id(40), name: "Gate locked", tone: "danger" as const }],
    notes: [],
    removable_files: [id(50)],
    is_customer_paying_delivery: false,
    may_decide_cancellation: false,
    is_own_cancel_request: false,
    history: [],
  };
  it("shows the customer's flags", () => {
    show(sheet(), { extras });
    expect(screen.getByText("Gate locked")).toBeTruthy();
  });
  it("shows why an order is kept for later and what was offered", () => {
    show(
      sheet(
        {},
        {
          is_deferred: true,
          defer_reason: "other",
          defer_reason_text: "Waiting for salary",
          defer_offer: "Free delivery",
          call_back_on: "2026-12-30",
        },
      ),
    );
    expect(screen.getByText("Other · Waiting for salary")).toBeTruthy();
    expect(screen.getByText("Free delivery")).toBeTruthy();
  });
  it("offers to remove only a photo this person may take away, with a reason", async () => {
    const removeFile = vi.fn(async () => ({ ok: true as const, data: null }));
    const file = { purpose: "job_photo", file_name: "a.jpg", storage_path: "x", at: "" };
    show(
      sheet({
        files: [
          { ...file, id: id(50) },
          { ...file, id: id(51) },
        ],
      }),
      {
        extras,
        actions: { ...actionsOf(), removeFile },
      },
    );
    expect(screen.getAllByRole("button", { name: "Remove" })).toHaveLength(1);
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    const box = screen.getByRole("dialog");
    fireEvent.change(within(box).getByRole("textbox"), { target: { value: "Wrong order" } });
    await act(async () => fireEvent.click(within(box).getByRole("button", { name: "Remove" })));
    expect(removeFile).toHaveBeenCalledWith(
      { attachmentId: id(50), reason: "Wrong order" },
      expect.any(String),
    );
  });
  it("gives the place of photos that never arrived back, and says which they are (DL-6216)", () => {
    const files = [50, 51, 52, 53, 54].map((n) => ({
      id: id(n),
      purpose: "job_photo",
      file_name: `p${n}.jpg`,
      storage_path: `x${n}`,
      at: "",
    }));
    const photo: SheetField = {
      id: id(60),
      label: "Meter photo",
      type: "photo",
      options: [],
      required_before_stage_id: null,
      value: null,
    };
    const { unmount } = show(sheet({ files, fields: [photo] }), { extras });
    expect(screen.getByRole("combobox", { name: "Meter photo" })).toBeTruthy();
    expect(screen.getAllByRole("button", { name: "View" })).toHaveLength(5);
    unmount();
    show(sheet({ files, fields: [photo] }), {
      extras: { ...extras, broken_files: files.map((f) => f.id) },
    });
    expect(screen.getByLabelText("Meter photo").getAttribute("type")).toBe("file");
    expect(screen.getAllByText(/upload did not finish/)).toHaveLength(5);
    expect(screen.queryByRole("button", { name: "View" })).toBeNull();
  });
  it("lets nobody approve a verification photo that is still being sent (DL-6217)", () => {
    const file = {
      id: id(50),
      purpose: "verification_photo",
      file_name: "v.jpg",
      storage_path: "x50",
      at: "",
    };
    const stages = [
      { id: id(12), name: "Check", tag: "verification", sort_order: 1, is_hidden: false },
    ];
    const s = sheet({ files: [file], stages: stages as never }, { stage_id: id(12) });
    const can = { move: true, cancel: true, approveCancel: false, verify: true, dispatch: true };
    const approve = () => screen.getByRole("button", { name: "Approve" }) as HTMLButtonElement;
    const first = show(s, { can, extras: { ...extras, arriving_files: [file.id] } });
    expect(screen.getByText(/still being sent\. Open this page again/)).toBeTruthy();
    expect(approve().disabled).toBe(true);
    first.unmount();
    const second = show(s, { can, extras: { ...extras, broken_files: [file.id] } });
    expect(screen.getByText("Add a verification photo first.")).toBeTruthy();
    expect(approve().disabled).toBe(true);
    second.unmount();
    show(s, { can, extras });
    expect(approve().disabled).toBe(false);
  });
  it("tells staff about the extra charge only while no delivery fee is on", () => {
    const words = /Do not pay the driver any extra charge/;
    const { unmount } = show(sheet({}, { external_driver_id: id(30) }), { extras });
    expect(screen.getByText(words)).toBeTruthy();
    unmount();
    show(sheet({}, { external_driver_id: id(30) }), {
      extras: { ...extras, is_customer_paying_delivery: true },
    });
    expect(screen.queryByText(words)).toBeNull();
  });
  it("offers the waiting cancellation to whoever may decide it, by role or in charge (DL-5922)", async () => {
    const waiting = { cancel_requested_at: "2026-11-22T10:42:00Z", cancel_reason: "duplicate" };
    const first = show(sheet({}, waiting), { extras });
    expect(screen.queryByRole("button", { name: "Decide" })).toBeNull();
    first.unmount();
    const decideCancel = vi.fn(async () => ({ ok: true as const, data: undefined }));
    const second = show(sheet({}, waiting), {
      extras: { ...extras, may_decide_cancellation: true },
      actions: { ...actionsOf(), decideCancel },
    });
    fireEvent.click(screen.getByRole("button", { name: "Decide" }));
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Approve cancellation" })),
    );
    expect(decideCancel).toHaveBeenCalledWith(
      { jobId: id(1), approve: true, note: null },
      expect.any(String),
    );
    second.unmount();
    // Their own request: they can take it back, and someone else approves.
    show(sheet({}, waiting), {
      extras: { ...extras, may_decide_cancellation: true, is_own_cancel_request: true },
    });
    fireEvent.click(screen.getByRole("button", { name: "Decide" }));
    expect(screen.queryByRole("button", { name: "Approve cancellation" })).toBeNull();
    expect(screen.getByText(/someone else approves it/)).toBeTruthy();
  });
});
