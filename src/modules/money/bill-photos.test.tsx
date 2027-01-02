import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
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
const show = (
  d: BillPhotos | null,
  a = actions(),
  bill: { amount: number; number: string } | null = { amount: 900, number: "INV-900" },
) => {
  render(
    <BillPhotosPanel
      jobId="11111111-1111-4111-8111-111111111111"
      data={d}
      bill={bill}
      currency="INR"
      actions={a}
    />,
  );
  return a;
};
const pick = (file = new File(["x"], "bill.jpg", { type: "image/jpeg" })) =>
  fireEvent.change(document.querySelector('input[type="file"]')!, { target: { files: [file] } });

describe("photos of the bill (DL-5730 to DL-5741)", () => {
  beforeEach(() => {
    check.mockReset();
  });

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
  it("refuses a file above 5 MB or of another kind before anything is sent", async () => {
    const a = show(data());
    const big = new File(["x"], "b.jpg", { type: "image/jpeg" });
    Object.defineProperty(big, "size", { value: 5 * 1024 * 1024 + 1 });
    pick(big);
    expect((await screen.findByRole("alert")).textContent).toMatch(/5 MB/);
    pick(new File(["x"], "b.svg", { type: "image/svg+xml" }));
    await vi.waitFor(() => expect(screen.getByRole("alert").textContent).toMatch(/type of file/i));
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
    // The new photo is in the list as soon as it is saved.
    const a = show(data({ is_check_on: true, photos: [{ ...photo, id: "new" }] }));
    pick();
    await vi.waitFor(() =>
      expect(a.sendCheck).toHaveBeenCalledWith({
        attachmentId: "new",
        answer: "differs",
        readAmount: "850",
        numberSeen: true,
      }),
    );
    const row = screen.getByRole("listitem");
    await vi.waitFor(() =>
      expect(row.textContent).toMatch(
        /differs, please look: HomeDesk read ₹850\.00 on the photo, the bill says ₹900\.00/i,
      ),
    );
  });
  it("says of each photo what the check found, beside both amounts", () => {
    const seen = (check: { answer: string; read_amount: number | null; bill_amount: number }) => ({
      ...photo,
      id: check.answer,
      check,
    });
    show(
      data({
        is_check_on: true,
        photos: [
          seen({ answer: "matches", read_amount: 900, bill_amount: 900 }),
          seen({ answer: "differs", read_amount: 850, bill_amount: 900 }),
          seen({ answer: "unread", read_amount: null, bill_amount: 900 }),
          seen({ answer: "looked_at", read_amount: null, bill_amount: 900 }),
          { ...photo, id: "never checked" },
        ],
      }),
    );
    const rows = screen.getAllByRole("listitem").map((r) => r.textContent);
    expect(rows[0]).toMatch(/matches: HomeDesk read ₹900\.00 on the photo, the same as the bill/i);
    expect(rows[1]).toMatch(/differs, please look/i);
    expect(rows[2]).toMatch(/could not read/i);
    expect(rows[3]).toMatch(/the office has looked at it/i);
    expect(rows[4]).not.toMatch(/matches|differs|could not|looked/i);
  });
  it("follows the bill when it is corrected after the check", () => {
    const checked = (answer: string, read_amount: number, bill_amount: number) =>
      data({
        is_check_on: true,
        photos: [{ ...photo, check: { answer, read_amount, bill_amount } }],
      });
    show(checked("differs", 850, 900), actions(), { amount: 850, number: "INV-900" });
    expect(screen.getByRole("listitem").textContent).toMatch(/matches/i);
    cleanup();
    show(checked("matches", 900, 900), actions(), { amount: 700, number: "INV-900" });
    expect(screen.getByRole("listitem").textContent).toMatch(/differs.*₹900\.00.*₹700\.00/i);
  });
  it("no longer says that the office has looked once the bill has another amount", () => {
    const looked = data({
      is_check_on: true,
      photos: [{ ...photo, check: { answer: "looked_at", read_amount: null, bill_amount: 900 } }],
    });
    show(looked, actions(), { amount: 700, number: "INV-900" });
    expect(screen.getByRole("listitem").textContent).not.toMatch(/looked/i);
  });
  it("compares nothing without one bill to compare with", async () => {
    const a = show(
      data({
        is_check_on: true,
        photos: [{ ...photo, check: { answer: "matches", read_amount: 900, bill_amount: 900 } }],
      }),
      actions(),
      null,
    );
    expect(screen.getByRole("listitem").textContent).not.toMatch(/matches|differs/i);
    pick();
    await vi.waitFor(() => expect(a.prepare).toHaveBeenCalledTimes(1));
    await new Promise((r) => setTimeout(r, 20));
    expect(check).not.toHaveBeenCalled();
  });
  it("saves the answer against the bill as it is when the reading ends", async () => {
    let finish: (answer: unknown) => void = () => {};
    check.mockReturnValue(new Promise((r) => (finish = r)));
    const a = actions();
    const panel = (over: Partial<BillPhotos>, amount: number) => (
      <BillPhotosPanel
        jobId="11111111-1111-4111-8111-111111111111"
        data={data({ is_check_on: true, photos: [{ ...photo, id: "new" }], ...over })}
        bill={{ amount, number: "INV-900" }}
        currency="INR"
        actions={a}
      />
    );
    const { rerender } = render(panel({}, 900));
    pick();
    await screen.findByText(/comparing the photo/i);
    // A colleague corrects the bill while the photo is read.
    rerender(panel({}, 850));
    finish({ answer: "differs", amount: 850, numberSeen: false });
    await vi.waitFor(() =>
      expect(a.sendCheck).toHaveBeenCalledWith(
        expect.objectContaining({ answer: "matches", readAmount: "850" }),
      ),
    );
  });
  it("reads nothing when the switch went off while the photo was being saved", async () => {
    let saved: (r: unknown) => void = () => {};
    const a = actions({ prepare: vi.fn(() => new Promise<never>((r) => (saved = r as never))) });
    const panel = (isOn: boolean) => (
      <BillPhotosPanel
        jobId="11111111-1111-4111-8111-111111111111"
        data={data({ is_check_on: isOn })}
        bill={{ amount: 900, number: "INV-900" }}
        currency="INR"
        actions={a}
      />
    );
    const { rerender } = render(panel(true));
    pick();
    await vi.waitFor(() => expect(a.prepare).toHaveBeenCalledTimes(1));
    rerender(panel(false));
    saved({ ok: true, data: { attachmentId: "new", path: "p", token: "t" } });
    await new Promise((r) => setTimeout(r, 20));
    expect(check).not.toHaveBeenCalled();
  });
  it("says that it could not read when the reader itself fails", async () => {
    check.mockRejectedValue(new Error("no connection"));
    show(data({ is_check_on: true, photos: [{ ...photo, id: "new" }] }));
    pick();
    await screen.findByText(/could not read/i);
    expect(screen.queryByText(/comparing the photo/i)).toBeNull();
  });
  it("says which photos it compares", () => {
    show(data({ is_check_on: true }));
    expect(
      screen.getByText(/when the order has one bill.*PDF files are not compared/i),
    ).toBeTruthy();
  });
  it("says that the check can be wrong, and only where the company uses it", () => {
    const line = /can misread a photo.*the typed amount always counts/i;
    show(data());
    expect(screen.queryByText(line)).toBeNull();
    cleanup();
    show(data({ is_check_on: true }));
    expect(screen.getByText(line)).toBeTruthy();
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
