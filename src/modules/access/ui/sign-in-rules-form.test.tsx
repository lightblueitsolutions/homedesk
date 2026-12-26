// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { SignInRulesForm } from "./SignInRulesForm";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
afterEach(cleanup);

const initial = { idleSignOutMinutes: 480, dailySignOutTime: null, timeZone: "Asia/Kolkata" };
const saveButton = () => screen.getByRole("button", { name: /Save sign-out rules|Saved|Saving/ });

describe("Sign-in Rules form (DL-3140)", () => {
  it("saves what was typed, in minutes, and says so on the button", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: null });
    render(<SignInRulesForm initial={initial} save={save} />);
    fireEvent.change(screen.getByLabelText("Automatic sign-out after inactivity"), {
      target: { value: "12" },
    });
    expect(screen.getByText("Not saved yet: press Save in this section.")).toBeTruthy();
    fireEvent.click(saveButton());
    await waitFor(() => expect(saveButton().textContent).toContain("Saved"));
    expect(save).toHaveBeenCalledWith({ idleSignOutMinutes: 720, dailySignOutTime: "" });
    expect(screen.queryByText("Not saved yet: press Save in this section.")).toBeNull();
  });

  it("sends the daily time when it is switched on", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: null });
    render(<SignInRulesForm initial={initial} save={save} />);
    fireEvent.click(screen.getByRole("switch"));
    fireEvent.change(screen.getByLabelText("Daily sign-out time"), { target: { value: "22:30" } });
    fireEvent.click(saveButton());
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith({ idleSignOutMinutes: 480, dailySignOutTime: "22:30" }),
    );
  });

  it("shows a refusal and keeps what was typed", async () => {
    const save = vi.fn().mockResolvedValue({ ok: false, errors: ["idle_invalid"] });
    render(<SignInRulesForm initial={initial} save={save} />);
    const box = screen.getByLabelText<HTMLInputElement>("Automatic sign-out after inactivity");
    fireEvent.change(box, { target: { value: "20" } });
    fireEvent.click(saveButton());
    await waitFor(() => expect(screen.getByRole("alert")).toBeTruthy());
    expect(box.value).toBe("20");
    expect(saveButton().textContent).toContain("Save sign-out rules");
  });

  it("does not send a value outside 1 hour to 30 days", () => {
    const save = vi.fn();
    render(<SignInRulesForm initial={initial} save={save} />);
    fireEvent.change(screen.getByLabelText("Automatic sign-out after inactivity"), {
      target: { value: "0" },
    });
    expect((saveButton() as HTMLButtonElement).disabled).toBe(true);
    expect(save).not.toHaveBeenCalled();
  });
});
