import { describe, expect, it } from "vitest";
import { acceptFor, canAddMore, isAcceptedFile, type OrderUploads } from "./order-uploads";

describe("order uploads", () => {
  it("offers PDF only where the rule allows it", () => {
    expect(acceptFor("photo")).not.toContain("pdf");
    expect(acceptFor("photo_or_pdf")).toContain("application/pdf");
  });
  it("checks type and size before sending", () => {
    expect(isAcceptedFile("photo", "image/jpeg", 1000)).toBe(true);
    expect(isAcceptedFile("photo", "application/pdf", 1000)).toBe(false);
    expect(isAcceptedFile("photo_or_pdf", "application/pdf", 1000)).toBe(true);
    expect(isAcceptedFile("photo_or_pdf", "text/plain", 1000)).toBe(false);
    expect(isAcceptedFile("photo", "image/png", 0)).toBe(false);
    expect(isAcceptedFile("photo", "image/png", 6 * 1024 * 1024)).toBe(false);
  });
  it("stops at the rule's most files", () => {
    const u = {
      is_on: true,
      is_mandatory: true,
      file_kind: "photo",
      instruction: null,
      max_files: 1,
      required_stage_name: "Completed",
      is_missing: false,
      is_locked: true,
      can_add: true,
      files: [],
    } as Extract<OrderUploads, { is_on: true }>;
    expect(canAddMore(u)).toBe(true);
    const file = {
      id: "f",
      file_name: "a.jpg",
      mime_type: "image/jpeg",
      size_bytes: 1,
      storage_path: "p",
      at: "",
      by: null,
      is_stored: true,
      can_remove: false,
    };
    expect(canAddMore({ ...u, files: [file] })).toBe(false);
    expect(canAddMore({ ...u, can_add: false })).toBe(false);
  });
});
