import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

const push = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, back: vi.fn() }) }));
type Upload = (
  prepare: unknown,
  abandon: unknown,
  meta: { jobId: string; fileName: string },
) => Promise<{ ok: boolean; errors?: string[] }>;
const uploadDirect = vi.fn<Upload>();
vi.mock("@/modules/jobs/direct-upload", async (real) => ({
  ...(await real<typeof import("@/modules/jobs/direct-upload")>()),
  uploadDirect,
}));
const { NewComplaintScreen } = await import("./ui/NewComplaintScreen");

const photo = (name: string, over: { type?: string; size?: number } = {}) => {
  const f = new File(["x"], name, { type: over.type ?? "image/jpeg" });
  if (over.size) Object.defineProperty(f, "size", { value: over.size });
  return f;
};
const submit = vi.fn(async () => ({
  ok: true as const,
  data: { id: "c9", complaint_number: "CMP-9" },
}));
const open = () =>
  render(
    <NewComplaintScreen
      context={{
        customer: { id: "p1", name: "Asha", mobile: null },
        job: { id: "j1", job_number: "PD-1", branch_id: "b1" },
        ratingId: null,
      }}
      branches={[{ id: "b1", name: "Central" }]}
      initialBranchId="b1"
      initialOptions={{
        categories: [{ id: "k1", label: "Late" }],
        staff: [{ id: "s1", name: "Manu" }],
        default_staff_id: "s1",
      }}
      optionsFor={vi.fn()}
      searchCustomers={vi.fn()}
      customerOrders={vi.fn(async () => [])}
      submit={submit}
      photoActions={{ prepare: vi.fn(), abandon: vi.fn() }}
    />,
  );
const pick = (...files: File[]) =>
  fireEvent.change(screen.getByLabelText("Add a photo"), { target: { files } });
const save = () => {
  fireEvent.change(screen.getByLabelText(/What happened/), { target: { value: "Broken seal" } });
  fireEvent.click(screen.getByRole("button", { name: "Save complaint" }));
};

beforeEach(() => {
  cleanup();
  push.mockClear();
  submit.mockClear();
  uploadDirect.mockReset().mockResolvedValue({ ok: true });
});

describe("photos on a new complaint (DL-6421)", () => {
  it("sends nothing before the complaint is saved, then each photo, then opens it", async () => {
    open();
    pick(photo("a.jpg"), photo("b.jpg"));
    expect(screen.getByText("a.jpg")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Remove a.jpg" }));
    expect(screen.queryByText("a.jpg")).toBeNull();
    pick(photo("c.jpg"));
    expect(uploadDirect).not.toHaveBeenCalled();
    save();
    await waitFor(() => expect(push).toHaveBeenCalledWith("/complaints/c9"));
    expect(uploadDirect.mock.calls.map((c) => [c[2].jobId, c[2].fileName])).toEqual([
      ["c9", "b.jpg"],
      ["c9", "c.jpg"],
    ]);
  });

  it("says what cannot be added", async () => {
    open();
    pick(photo("big.jpg", { size: 6 * 1024 * 1024 }));
    // A big photo is first made smaller; only one that cannot be is refused (DL-6230).
    expect((await screen.findByRole("alert")).textContent).toContain("6.0 MB");
    pick(photo("note.pdf", { type: "application/pdf" }));
    expect(screen.queryByText("note.pdf")).toBeNull();
    expect(screen.getByRole("alert")).toBeTruthy();
    pick(...["1", "2", "3", "4", "5", "6", "7"].map((n) => photo(`${n}.jpg`)));
    expect(screen.queryByText("7.jpg")).toBeNull();
    expect(screen.queryByLabelText("Add a photo")).toBeNull();
    expect(screen.getByText(/most photos allowed/)).toBeTruthy();
  });

  it("keeps the saved complaint and offers a photo again that did not go through", async () => {
    uploadDirect
      .mockResolvedValueOnce({ ok: true })
      .mockResolvedValueOnce({ ok: false, errors: ["failed"] })
      .mockResolvedValueOnce({ ok: true });
    open();
    pick(photo("a.jpg"), photo("b.jpg"));
    save();
    await screen.findByText(/CMP-9 is saved. 1 photo could not be sent/);
    expect(push).not.toHaveBeenCalled();
    expect(screen.queryByRole("button", { name: "Save complaint" })).toBeNull();
    expect(screen.getByRole("button", { name: "Open the complaint" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Send the photo again" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/complaints/c9"));
    expect(uploadDirect.mock.calls.map((c) => c[2].fileName)).toEqual(["a.jpg", "b.jpg", "b.jpg"]);
    expect(submit).toHaveBeenCalledOnce();
  });

  it("waits with saving until a big photo is made smaller, so it is never left out (DL-6230)", async () => {
    let give!: (b: ImageBitmap) => void;
    vi.stubGlobal("createImageBitmap", () => new Promise<ImageBitmap>((r) => (give = r)));
    open();
    pick(photo("big.jpg", { size: 6 * 1024 * 1024 }));
    const saveButton = () =>
      screen.getByRole<HTMLButtonElement>("button", { name: "Save complaint" });
    expect(saveButton().disabled).toBe(true);
    expect(screen.getByRole("button", { name: "Making the photo smaller…" })).toBeTruthy();
    give({ width: 0, height: 0, close: () => undefined } as ImageBitmap);
    await waitFor(() => expect(saveButton().disabled).toBe(false));
    vi.unstubAllGlobals();
  });
});
