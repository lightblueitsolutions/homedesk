import { cleanup, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { OrderUploadsPanel, type OrderUploadActions } from "./components/OrderUploadsPanel";
import type { OrderUploads } from "./order-uploads";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
afterEach(cleanup);

const file = (id: string, name: string, from_customer: boolean) => ({
  id,
  file_name: name,
  mime_type: "image/jpeg",
  size_bytes: 1,
  storage_path: id,
  at: "2026-12-26T10:00:00Z",
  by: null,
  is_stored: true,
  can_remove: true,
  from_customer,
});
const show = (over: Partial<Extract<OrderUploads, { is_on: true }>>) =>
  render(
    <OrderUploadsPanel
      jobId="j1"
      actions={{} as OrderUploadActions}
      data={{
        is_on: true,
        is_mandatory: true,
        file_kind: "photo",
        instruction: null,
        max_files: 1,
        max_file_mb: 5,
        required_stage_name: "Completed",
        is_missing: false,
        is_locked: false,
        can_add: true,
        files: [],
        ...over,
      }}
    />,
  );

// A photo that came with the booking is not the file the work asks for (DL-6424).
describe("a photo from the customer beside the files of the staff", () => {
  it("leaves the staff their place", () => {
    show({ is_missing: true, files: [file("c", "From the customer", true)] });
    expect(screen.getByRole("button", { name: /Add/ })).toBeTruthy();
  });
  it("can be removed while the staff's own file must stay", () => {
    show({
      is_locked: true,
      files: [file("c", "From the customer", true), file("s", "Bill", false)],
    });
    const row = (name: string) => within(screen.getByText(name).closest("li")!);
    expect(row("From the customer").queryByRole("button", { name: "Remove" })).toBeTruthy();
    expect(row("Bill").queryByRole("button", { name: "Remove" })).toBeNull();
  });
});
