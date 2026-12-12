import { act, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({ usePathname: () => "/" }));

import { UpdateBanner } from "./UpdateBanner";

// Standard 6.1 section 9.6 (DL-3430): checks at load, never reloads by itself, and asks first
// when something typed is not saved.

describe("update banner", () => {
  const reload = vi.fn();
  beforeEach(() => {
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({ ok: true, json: async () => ({ id: "a-newer-deployment" }) }),
    );
    Object.defineProperty(window, "location", {
      configurable: true,
      value: { ...window.location, reload },
    });
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    reload.mockReset();
  });

  it("shows at once when the page loads, without waiting a minute", async () => {
    render(<UpdateBanner />);
    expect(await screen.findByText("A new version of HomeDesk is available.")).toBeTruthy();
    expect(reload).not.toHaveBeenCalled();
  });

  it("updates on the click when nothing is unsaved", async () => {
    render(<UpdateBanner />);
    fireEvent.click(await screen.findByRole("button", { name: "Refresh now" }));
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it("asks first when something typed is not saved", async () => {
    const { container } = render(
      <>
        <input aria-label="Note" />
        <UpdateBanner />
      </>,
    );
    const box = container.querySelector("input")!;
    act(() => {
      fireEvent.input(box, { target: { value: "half written" } });
    });
    fireEvent.click(await screen.findByRole("button", { name: "Refresh now" }));
    expect(reload).not.toHaveBeenCalled();
    expect(screen.getByText("You have unsaved changes")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Stay and save first" }));
    expect(screen.queryByText("You have unsaved changes")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Refresh now" }));
    fireEvent.click(screen.getByRole("button", { name: "Update anyway" }));
    expect(reload).toHaveBeenCalledTimes(1);
  });
});
