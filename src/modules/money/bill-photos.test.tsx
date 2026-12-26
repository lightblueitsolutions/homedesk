import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { BillPhotosPanel, type BillPhotoActions } from "./components/BillPhotosPanel";
import type { BillPhotos } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));
// The browser part that sends the file to storage has its own tests: here it only records the file.
vi.mock("@/modules/jobs/direct-upload", async (original) => ({
  ...(await original<typeof import("@/modules/jobs/direct-upload")>()),
  uploadDirect: async (prepare: (m: unknown, k: string) => Promise<{ ok: boolean }>) => {
    const r = await prepare({}, "key");
    return r.ok ? { ok: true, data: undefined } : r;
  },
}));
const check = vi.fn();
vi.mock("./bill-photo/check", () => ({ checkBillPhoto: (...a: unknown[]) => check(...a) }));

const data = (over: Partial<BillPhotos> = {}): BillPhotos => ({
  photos: [],
  max_photos: 5,
  can_change: true,
  can_add: true,
  is_check_on: false,
  ...over,
});
const photo = {
  id: "p1",
  file_name: "bill.jpg",
  mime_type: "image/jpeg",
  storage_path: "t/customers/c/jobs/j/x.jpg",
  at: "2026-12-26T05:00:00Z",
  by: "Reception",
  is_stored: true,
  can_remove: true,
  check: null,
};
const actions = (over: Partial<BillPhotoActions> = {}): BillPhotoActions => ({
  prepare: vi.fn(async () => ({
    ok: true as const,
    data: { attachmentId: "new", path: "p", token: "t" },
  })),
  abandon: vi.fn(async () => ({ ok: true as const, data: null })),
  remove: vi.fn(async () => ({ ok: true as const, data: null })),
  sendCheck: vi.fn(async () => ({ ok: true as const, data: null })),
  fileLink: vi.fn(async () => null),
  ...over,
});
const show = (d: BillPhotos | null, a = actions()) => {
  render(
    <BillPhotosPanel
      jobId="11111111-1111-4111-8111-111111111111"
      data={d}
      bill={{ amount: 900, number: "INV-900" }}
      currency="INR"
      actions={a}
    />,
  );
  return a;
};
const pick = (file = new File(["x"], "bill.jpg", { type: "image/jpeg" })) =>
  fireEvent.change(document.querySelector('input[type="file"]')!, { target: { files: [file] } });

describe("photos of the bill (DL-5730 to DL-5735)", () => {
  beforeEach(() => check.mockReset());

  it("shows nothing to someone who may not see the order's money", () => {
    show(null);
    expect(screen.queryByText(/photos of the bill/i)).toBeNull();
  });
  it("lists the photos, also after completion, and offers no change to those who may not", () => {
    show(data({ photos: [{ ...photo, can_remove: false }], can_change: false, can_add: false }));
    expect(screen.getByText("bill.jpg")).toBeTruthy();
    expect(screen.getByRole("button", { name: /view/i })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /remove/i })).toBeNull();
    expect(document.querySelector('input[type="file"]')).toBeNull();
  });
  it("refuses a file above 5 MB or of another kind before anything is sent", () => {
    const a = show(data());
    const big = new File(["x"], "b.jpg", { type: "image/jpeg" });
    Object.defineProperty(big, "size", { value: 5 * 1024 * 1024 + 1 });
    pick(big);
    expect(screen.getByRole("alert").textContent).toMatch(/5 MB/);
    pick(new File(["x"], "b.svg", { type: "image/svg+xml" }));
    expect(screen.getByRole("alert").textContent).toMatch(/type of file/i);
    expect(a.prepare).not.toHaveBeenCalled();
  });
  it("adds a photo and reads nothing while the check is off", async () => {
    const a = show(data());
    pick();
    await vi.waitFor(() => expect(a.prepare).toHaveBeenCalledTimes(1));
    await new Promise((r) => setTimeout(r, 20));
    expect(check).not.toHaveBeenCalled();
    expect(a.sendCheck).not.toHaveBeenCalled();
  });
  it("with the check on, compares after the photo is saved and says when it differs", async () => {
    check.mockResolvedValue({ answer: "differs", amount: 850, numberSeen: true });
    const a = show(data({ is_check_on: true }));
    pick();
    await vi.waitFor(() =>
      expect(a.sendCheck).toHaveBeenCalledWith({
        attachmentId: "new",
        answer: "differs",
        readAmount: "850",
        numberSeen: true,
      }),
    );
    expect(await screen.findByText(/photo shows ₹850\.00.*bill says ₹900\.00/i)).toBeTruthy();
  });
  it("takes no second photo while it reads the first", async () => {
    let finish: (answer: unknown) => void = () => {};
    check.mockReturnValue(new Promise((r) => (finish = r)));
    show(data({ is_check_on: true }));
    const add = () => screen.getByRole("button", { name: /add a photo/i }) as HTMLButtonElement;
    pick();
    await screen.findByText(/comparing the photo/i);
    expect(add().disabled).toBe(true);
    finish({ answer: "matches", amount: 900, numberSeen: false });
    await vi.waitFor(() => expect(add().disabled).toBe(false));
  });
  it("never reads a PDF", async () => {
    const a = show(data({ is_check_on: true }));
    pick(new File(["x"], "b.pdf", { type: "application/pdf" }));
    await vi.waitFor(() => expect(a.prepare).toHaveBeenCalledTimes(1));
    await new Promise((r) => setTimeout(r, 20));
    expect(check).not.toHaveBeenCalled();
  });
  it("removes a photo only with a reason", async () => {
    const a = show(data({ photos: [photo] }));
    fireEvent.click(screen.getByRole("button", { name: /remove/i }));
    const confirm = () => screen.getAllByRole("button", { name: /remove/i }).at(-1)!;
    expect((confirm() as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/^reason/i), { target: { value: "Wrong bill" } });
    fireEvent.click(confirm());
    await vi.waitFor(() =>
      expect(a.remove).toHaveBeenCalledWith({ attachmentId: "p1", reason: "Wrong bill" }),
    );
  });
});
