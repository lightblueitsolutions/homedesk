import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { isAcceptedPhoto, complaintErrorKeys, COMPLAINT_PHOTO_MAX_BYTES } = await import("./model");
const { ComplaintPhotosPanel } = await import("./ui/ComplaintPhotosPanel");

const photo = (over = {}) => ({
  id: "a1",
  file_name: "damage.jpg",
  mime_type: "image/jpeg",
  size_bytes: 2000,
  storage_path: "t/customers/c/complaints/x/a.jpg",
  at: "2026-12-03T10:00:00Z",
  by: "Meera",
  is_stored: true,
  can_remove: true,
  ...over,
});
const data = (over = {}) => ({
  max_photos: 6,
  max_file_mb: 5,
  can_add: true,
  photos: [photo()],
  ...over,
});
const actions = () => ({
  prepare: vi.fn(),
  abandon: vi.fn(),
  remove: vi.fn().mockResolvedValue({ ok: true, data: undefined }),
  link: vi.fn().mockResolvedValue(null),
});

describe("complaint photo rules", () => {
  it("accepts photos only, up to 5 MB", () => {
    expect(isAcceptedPhoto("image/jpeg", 1000)).toBe(true);
    expect(isAcceptedPhoto("image/heic", COMPLAINT_PHOTO_MAX_BYTES)).toBe(true);
    expect(isAcceptedPhoto("application/pdf", 1000)).toBe(false);
    expect(isAcceptedPhoto("image/png", COMPLAINT_PHOTO_MAX_BYTES + 1)).toBe(false);
    expect(isAcceptedPhoto("image/png", 0)).toBe(false);
  });

  it("knows the photo refusals", () => {
    expect(complaintErrorKeys({ hint: "photo_limit" })).toEqual(["photo_limit"]);
    expect(complaintErrorKeys({ hint: "complaint_closed" })).toEqual(["complaint_closed"]);
    expect(complaintErrorKeys({ hint: "file_too_big" })).toEqual(["file_too_big"]);
  });
});

describe("complaint photos panel", () => {
  it("lists the photos with who added them and offers to add one", () => {
    render(
      <ComplaintPhotosPanel complaintId="x" data={data()} actions={actions()} closed={false} />,
    );
    expect(screen.getByText(/damage\.jpg/)).toBeTruthy();
    expect(screen.getByText(/Meera/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Add a photo" })).toBeTruthy();
  });

  it("marks a photo whose file never arrived and hides its view button", () => {
    render(
      <ComplaintPhotosPanel
        complaintId="x"
        data={data({ photos: [photo({ is_stored: false })] })}
        actions={actions()}
        closed={false}
      />,
    );
    expect(screen.getByText(/not finished/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "View" })).toBeNull();
  });

  it("offers no add button when the person cannot add, and says so when closed", () => {
    render(
      <ComplaintPhotosPanel
        complaintId="x"
        data={data({ can_add: false, photos: [photo({ can_remove: false })] })}
        actions={actions()}
        closed
      />,
    );
    expect(screen.queryByRole("button", { name: "Add a photo" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
    expect(screen.getByText(/closed/i)).toBeTruthy();
  });

  it("shows nothing to someone with nothing to look at and nothing to add", () => {
    const { container } = render(
      <ComplaintPhotosPanel
        complaintId="x"
        data={data({ can_add: false, photos: [] })}
        actions={actions()}
        closed={false}
      />,
    );
    expect(container.textContent).toBe("");
  });

  it("says before sending that a photo is too big", async () => {
    render(
      <ComplaintPhotosPanel complaintId="x" data={data()} actions={actions()} closed={false} />,
    );
    const input = screen.getByLabelText("Add a photo") as HTMLInputElement;
    const big = new File(["x"], "big.jpg", { type: "image/jpeg" });
    Object.defineProperty(big, "size", { value: 6 * 1024 * 1024 });
    fireEvent.change(input, { target: { files: [big] } });
    expect((await screen.findByRole("alert")).textContent).toMatch(/6\.0 MB/);
  });

  it("removes a photo only with a reason", async () => {
    const a = actions();
    render(<ComplaintPhotosPanel complaintId="x" data={data()} actions={a} closed={false} />);
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    const confirm = screen.getAllByRole("button", { name: "Remove" }).at(-1)!;
    expect((confirm as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Why is it removed?"), {
      target: { value: "Wrong photo" },
    });
    fireEvent.click(confirm);
    await waitFor(() =>
      expect(a.remove).toHaveBeenCalledWith(
        { attachmentId: "a1", reason: "Wrong photo" },
        expect.any(String),
      ),
    );
  });
});
