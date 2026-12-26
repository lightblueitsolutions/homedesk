import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { DisplaySettingsPanel } from "./DisplaySettingsPanel";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh }) }));

const initial = { clockShowDate: true, maskPhones: false };

describe("the screen display switches (Settings, Organisation Profile)", () => {
  it("saves one switch without touching the other, then redraws the page", async () => {
    const save = vi.fn(async () => true);
    render(<DisplaySettingsPanel initial={initial} save={save} />);
    fireEvent.click(screen.getByRole("switch", { name: /Hide phone numbers/ }));
    await waitFor(() => expect(refresh).toHaveBeenCalled());
    expect(save).toHaveBeenCalledWith(
      { clockShowDate: true, maskPhones: true },
      expect.any(String),
    );
  });

  it("puts the switch back and says so when the save fails", async () => {
    render(<DisplaySettingsPanel initial={initial} save={vi.fn(async () => false)} />);
    const sw = screen.getByRole("switch", { name: /Hide phone numbers/ });
    fireEvent.click(sw);
    expect(await screen.findByRole("alert")).toBeTruthy();
    expect(sw.getAttribute("aria-checked")).toBe("false");
  });
});
