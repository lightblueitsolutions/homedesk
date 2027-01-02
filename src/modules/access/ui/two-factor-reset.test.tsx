import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { StaffTwoFactor, type TwoFactorState } from "./TwoFactorPanels";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const state = {
  mode: "mandatory",
  applies: true,
  role_methods: ["app"],
  methods: ["app"],
  has_app: true,
  starts_at: null,
} as unknown as TwoFactorState;

const show = (canReset: boolean) => {
  const reset = vi.fn(() => Promise.resolve({ ok: true as const, data: null }));
  render(
    <StaffTwoFactor
      staffId="s1"
      name="Asha"
      state={state}
      canReset={canReset}
      save={vi.fn()}
      reset={reset}
    />,
  );
  return reset;
};
const buttons = () => screen.getAllByRole("button", { name: "Reset two-step sign-in" });
const theLast = () => buttons().at(-1) as HTMLButtonElement;

// Standard 8.1 §5.7 (DL-5870).
describe("resetting somebody's two-step sign-in", () => {
  it("asks first whether the person was recognised outside HomeDesk", async () => {
    const reset = show(true);
    fireEvent.click(buttons()[0]!);
    expect(screen.getByText(/AI apps/)).toBeTruthy();
    expect(theLast().disabled).toBe(true);
    fireEvent.click(
      screen.getByRole("switch", { name: "I met Asha, or called a number that I already knew" }),
    );
    expect(theLast().disabled).toBe(false);
    fireEvent.click(theLast());
    await waitFor(() => expect(reset).toHaveBeenCalledWith("s1", true));
    cleanup();
  });

  it("asks again the next time", () => {
    show(true);
    fireEvent.click(buttons()[0]!);
    fireEvent.click(screen.getByRole("switch", { name: /I met Asha/ }));
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    fireEvent.click(buttons()[0]!);
    expect(theLast().disabled).toBe(true);
    cleanup();
  });

  it("is not offered to anybody else", () => {
    show(false);
    expect(screen.queryByRole("button", { name: "Reset two-step sign-in" })).toBeNull();
    cleanup();
  });
});
