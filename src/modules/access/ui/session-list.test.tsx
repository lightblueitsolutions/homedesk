// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { SessionList, type SessionRow } from "./SessionList";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
afterEach(cleanup);

const row = (sessionId: string, staffName: string): SessionRow => ({
  sessionId,
  device: "Chrome on Windows",
  place: null,
  ip: null,
  signedIn: "1 Dec",
  lastActive: "1 Dec",
  by: "password",
  isCurrent: false,
  isAssistant: false,
  staffName,
});

describe("signed-in devices", () => {
  it("the company list asks about the right person by name, and ends that device", async () => {
    const endOne = vi.fn().mockResolvedValue({ ok: true, data: { ended: 1 } });
    render(<SessionList rows={[row("s1", "Asha"), row("s2", "Binu")]} showNames endOne={endOne} />);
    fireEvent.click(screen.getAllByRole("button", { name: "Sign out" })[1]!);
    expect(screen.getByText(/Sign out Binu · Chrome on Windows\?/)).toBeTruthy();
    const buttons = screen.getAllByRole("button", { name: "Sign out" });
    fireEvent.click(buttons[buttons.length - 1]!);
    await waitFor(() => expect(endOne).toHaveBeenCalledWith("s2"));
  });

  it("a list that could not be read says so, not that nobody is signed in", () => {
    render(<SessionList rows={null} endOne={vi.fn()} />);
    expect(screen.getByText(/could not be loaded/)).toBeTruthy();
    expect(screen.queryByText("No devices are signed in.")).toBeNull();
  });

  it("says which device waits for the second check, and lets it be signed out", () => {
    render(<SessionList rows={[{ ...row("s1", "Asha"), owes: true }]} endOne={vi.fn()} />);
    expect(screen.getByText("Waiting for the second check")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Sign out" })).toBeTruthy();
  });
});
