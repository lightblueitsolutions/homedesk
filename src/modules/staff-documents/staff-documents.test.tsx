import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { byUrgency, fileProblem, staffDocErrorKeys, type StaffDocument } from "./model";
import { AddDocumentForm, DocumentList } from "./ui/StaffDocuments";
import { DocumentTypesScreen } from "./ui/DocumentTypesScreen";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const types = [
  { id: id(1), label: "ID proof", is_active: true, sort_order: 1 },
  { id: id(2), label: "Driving licence", is_active: true, sort_order: 2 },
  { id: id(3), label: "Old card", is_active: false, sort_order: 3 },
];

const doc = (n: number, over: Partial<StaffDocument> = {}): StaffDocument => ({
  id: id(100 + n),
  staff_id: id(50),
  staff_name: "Demo Field One",
  type_id: id(2),
  type_label: "Driving licence",
  document_number: "KL07 1234",
  expires_on: "2026-12-10",
  expiry_state: "expiring",
  mime_type: "image/jpeg",
  is_stored: true,
  added_at: "2026-11-23T05:00:00Z",
  added_by: "Demo Owner",
  is_mine_pending: false,
  views: 2,
  ...over,
});

const actions = () => ({
  prepare: vi.fn(),
  abandon: vi.fn(async () => ({ ok: true as const, data: undefined })),
  update: vi.fn(async () => ({ ok: true as const, data: undefined })),
  remove: vi.fn(async () => ({ ok: true as const, data: undefined })),
  open: vi.fn(async () => ({ ok: true as const, data: { url: "https://example.test/x" } })),
  views: vi.fn(async () => ({
    ok: true as const,
    data: [{ at: "2026-11-23T06:00:00Z", by: "Demo Owner" }],
  })),
});

describe("model", () => {
  it("accepts photos and PDFs up to 5 MB only", () => {
    expect(fileProblem("image/jpeg", 1000)).toBeNull();
    expect(fileProblem("application/pdf", 5 * 1024 * 1024)).toBeNull();
    expect(fileProblem("text/html", 1000)).toBe("file_type_invalid");
    expect(fileProblem("image/png", 5 * 1024 * 1024 + 1)).toBe("file_too_big");
    expect(fileProblem("image/png", 0)).toBe("file_too_big");
  });
  it("turns the database's refusal into known keys only", () => {
    expect(staffDocErrorKeys({ hint: "owner_only" })).toEqual(["owner_only"]);
    expect(staffDocErrorKeys({ hint: "select * from x", code: "42501" })).toEqual(["not_allowed"]);
    expect(staffDocErrorKeys({ hint: null, code: "XX000" })).toEqual(["failed"]);
  });
  it("puts expired first, then expiring, then the rest", () => {
    const list = byUrgency([
      doc(1, { expiry_state: "ok", expires_on: "2027-05-01" }),
      doc(2, { expiry_state: "none", expires_on: null }),
      doc(3, { expiry_state: "expired", expires_on: "2026-11-01" }),
      doc(4),
    ]);
    expect(list.map((d) => d.expiry_state)).toEqual(["expired", "expiring", "ok", "none"]);
  });
});

describe("add form", () => {
  it("offers only switched-on types and refuses a wrong file before sending", async () => {
    const a = actions();
    const { container } = render(<AddDocumentForm types={types} actions={a} />);
    noCheckbox(container);
    expect(screen.queryByRole("option", { name: "Old card" })).toBeNull();
    const input = container.querySelector('input[type="file"]') as HTMLInputElement;
    const bad = new File(["x"], "x.html", { type: "text/html" });
    fireEvent.change(input, { target: { files: [bad] } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Add document" })));
    expect(a.prepare).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toContain("photo");
  });
});

describe("document list", () => {
  it("the staff member sees state and date, never the number or an Open button", () => {
    const { container } = render(
      <DocumentList
        docs={[doc(1, { document_number: null, views: null })]}
        types={types}
        showStaff={false}
        isDesk={false}
        isOwner={false}
        actions={actions()}
        emptyKey="staffDocuments.list.empty"
      />,
    );
    noCheckbox(container);
    expect(screen.getByText("Expires soon")).toBeTruthy();
    expect(screen.queryByText("KL07 1234")).toBeNull();
    expect(screen.queryByRole("button", { name: "Open" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
  });

  it("the Owner opens (through the logged action), sees who opened it and removes with a reason", async () => {
    const a = actions();
    const tab = { opener: {}, location: { href: "" }, close: vi.fn() };
    const open = vi.spyOn(window, "open").mockReturnValue(tab as unknown as Window);
    render(
      <DocumentList
        docs={[doc(1)]}
        types={types}
        showStaff
        isDesk
        isOwner
        actions={a}
        emptyKey="staffDocuments.list.empty"
      />,
    );
    expect(screen.getByText("KL07 1234")).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Open" })));
    expect(a.open).toHaveBeenCalledWith(id(101), expect.any(String));
    expect(tab.location.href).toBe("https://example.test/x");
    expect(tab.opener).toBeNull();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Who opened it" })));
    expect(screen.getByText(/Demo Owner/, { selector: "li" })).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Remove" })));
    fireEvent.change(screen.getByLabelText(/Why is it removed/), { target: { value: "Renewed" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Remove document" })));
    expect(a.remove).toHaveBeenCalledWith(
      { documentId: id(101), reason: "Renewed" },
      expect.any(String),
    );
    open.mockRestore();
  });

  it("a person with the permission but not the Owner has no Remove button", () => {
    render(
      <DocumentList
        docs={[doc(1)]}
        types={types}
        showStaff
        isDesk
        isOwner={false}
        actions={actions()}
        emptyKey="staffDocuments.list.empty"
      />,
    );
    expect(screen.getByRole("button", { name: "Open" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
  });

  it("an unfinished upload of mine can be cleared", async () => {
    const a = actions();
    render(
      <DocumentList
        docs={[doc(1, { is_stored: false, is_mine_pending: true })]}
        types={types}
        showStaff={false}
        isDesk={false}
        isOwner={false}
        actions={a}
        emptyKey="staffDocuments.list.empty"
      />,
    );
    expect(screen.getByText("Upload not finished")).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Clear" })));
    expect(a.abandon).toHaveBeenCalledWith(id(101), expect.any(String));
  });
});

describe("document types", () => {
  it("switches a type with a toggle (never a tick box)", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: undefined }));
    const { container } = render(<DocumentTypesScreen types={types} save={save} />);
    noCheckbox(container);
    const switches = screen.getAllByRole("switch");
    expect(switches).toHaveLength(3);
    await act(async () => fireEvent.click(switches[0]!));
    expect(save).toHaveBeenCalledWith(
      {
        id: id(1),
        sortOrder: 1,
        label: "ID proof",
        isActive: false,
      },
      expect.any(String),
    );
  });
});
