import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import type { CompanyDownload, CompanyDownloads } from "../model";
import { ExportScreen } from "./ExportScreen";

const answer = vi.fn();
let state: CompanyDownloads;
const download = (over: Partial<CompanyDownload>): CompanyDownload => ({
  id: "00000000-0000-4000-8000-000000000001",
  asked_at: "2026-12-26T05:00:00Z",
  status: "ready",
  error: null,
  rows: 120,
  expires_at: "2026-12-27T05:00:00Z",
  files: 7,
  files_done: 7,
  missing: 0,
  parts: [
    { no: 1, bytes: 180_000_000 },
    { no: 2, bytes: 400 },
  ],
  ...over,
});
const show = (d: CompanyDownload[], over: Record<string, unknown> = {}) => {
  state = { has_email: true, has_password: true, downloads: d };
  return render(<ExportScreen removal={false} emailReady first={state} {...over} />);
};
const press = (name: string | RegExp) =>
  act(async () => void fireEvent.click(screen.getByRole("button", { name })));

beforeEach(() => {
  answer.mockReset();
  vi.stubGlobal(
    "fetch",
    vi.fn(async (_url: string, init?: RequestInit) =>
      init?.method === "POST"
        ? new Response(JSON.stringify(answer(JSON.parse(String(init.body)))))
        : new Response(JSON.stringify(state)),
    ),
  );
});

describe("asking for the download", () => {
  it("needs the password, sends it once and then shows the work", async () => {
    show([]);
    expect(
      (screen.getByRole("button", { name: "Make the download" }) as HTMLButtonElement).disabled,
    ).toBe(true);
    fireEvent.change(screen.getByLabelText("Your password"), { target: { value: "secret" } });
    answer.mockReturnValue({ outcome: "ok" });
    state = { ...state, downloads: [download({ status: "preparing", files: null, parts: [] })] };
    await press("Make the download");
    expect(answer).toHaveBeenCalledTimes(1);
    expect(answer.mock.calls[0]![0]).toMatchObject({ action: "ask", password: "secret" });
    expect(screen.getByText("Your download is being made")).toBeTruthy();
    expect(screen.queryByLabelText("Your password")).toBeNull();
  });
  it("says a wrong password is wrong and empties the box", async () => {
    show([]);
    fireEvent.change(screen.getByLabelText("Your password"), { target: { value: "no" } });
    answer.mockReturnValue({ outcome: "wrong" });
    await press("Make the download");
    expect(screen.getByRole("alert").textContent).toContain("That is not right");
    expect((screen.getByLabelText("Your password") as HTMLInputElement).value).toBe("");
  });
  it("takes a code from an email instead", async () => {
    show([]);
    answer.mockReturnValue({ outcome: "sent", email: "asha@example.com" });
    await press("Email me a code instead");
    expect(screen.getByText(/asha@example.com/)).toBeTruthy();
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "48 29 13" } });
    answer.mockReturnValue({ outcome: "ok" });
    await press("Make the download");
    expect(answer.mock.lastCall![0]).toMatchObject({ action: "ask", code: "482913" });
  });
  it("offers no code when none can be sent", () => {
    show([], { emailReady: false });
    expect(screen.queryByRole("button", { name: /code/ })).toBeNull();
  });
});

describe("the latest download", () => {
  it("lists every zip with its size, and asks for proof again only when a new one is wanted", async () => {
    show([download({})]);
    expect(screen.getByText(/120 rows and 7 photos and documents, in 2 zips/)).toBeTruthy();
    expect(screen.getByText("180 MB")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Download zip 2" })).toBeTruthy();
    expect(screen.queryByLabelText("Your password")).toBeNull();
    await press("Make a new download");
    expect(screen.getByLabelText("Your password")).toBeTruthy();
  });
  it("tells when photos were already missing, why one failed, and that one ended", () => {
    const { unmount } = show([download({ missing: 3 })]);
    expect(screen.getByText(/3 photos were already missing/)).toBeTruthy();
    unmount();
    const failed = show([download({ status: "failed", error: "photo_missing", parts: [] })]);
    expect(screen.getByRole("alert").textContent).toContain("one photo could not be read");
    failed.unmount();
    show([download({ status: "expired", parts: [] })]);
    expect(screen.getByText(/kept for 24 hours/)).toBeTruthy();
    expect(screen.getByLabelText("Your password")).toBeTruthy();
  });
  it("shows how far the packing is", () => {
    show([download({ status: "preparing", files: 4000, files_done: 1200 })]);
    expect(screen.getByRole("status").textContent).toContain(
      "2 zips are finished. Photos and documents packed: 1,200 of 4,000.",
    );
  });
});
