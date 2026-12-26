import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { MyDetailsForm } from "./ui/MyDetailsForm";
import { NewOrderAlertToggle } from "@/modules/messaging/components/NewOrderAlertToggle";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

describe("My profile: own name and phone (DL-5933)", () => {
  const setup = (
    save = vi.fn(async () => ({
      ok: true as const,
      data: { full_name: "Renu Menon", mobile: "+919811100322" },
    })),
  ) => {
    render(
      <MyDetailsForm
        initial={{ fullName: "Renu Sample", mobile: "+919811100321" }}
        countryCode="+91"
        save={save}
      />,
    );
    return save;
  };
  const button = () => screen.getByRole("button", { name: "Save" }) as HTMLButtonElement;

  it("saves a corrected name and phone", async () => {
    const save = setup();
    expect(button().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Renu Menon" } });
    fireEvent.change(screen.getByLabelText(/^Mobile/), { target: { value: "9811100322" } });
    await act(async () => fireEvent.click(button()));
    expect(save).toHaveBeenCalledWith(
      { fullName: "Renu Menon", mobile: "+919811100322" },
      expect.any(String),
    );
    expect(refresh).toHaveBeenCalled();
  });

  it("does not offer to save half a number or an empty name, and shows a refusal", async () => {
    setup(vi.fn(async () => ({ ok: false as const, errors: ["mobile_taken"] })) as never);
    fireEvent.change(screen.getByLabelText(/^Mobile/), { target: { value: "98" } });
    expect(button().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/^Mobile/), { target: { value: "9811100399" } });
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: " " } });
    expect(button().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Renu" } });
    await act(async () => fireEvent.click(button()));
    expect(screen.getByRole("alert").textContent).toMatch(/Another person/);
  });
});

describe("a phone alert for every new order (DL-5932)", () => {
  it("is a switch of one's own, and goes back when it was not saved", async () => {
    const save = vi
      .fn()
      .mockResolvedValueOnce({ ok: true, data: { on: true } })
      .mockResolvedValueOnce({ ok: false, errors: ["failed"] });
    render(<NewOrderAlertToggle initial={false} save={save} />);
    const toggle = screen.getByRole("switch", { name: /every new order/i });
    await act(async () => fireEvent.click(toggle));
    expect(save).toHaveBeenLastCalledWith(true, expect.any(String));
    expect(toggle.getAttribute("aria-checked")).toBe("true");
    await act(async () => fireEvent.click(toggle));
    expect(toggle.getAttribute("aria-checked")).toBe("true");
    expect(screen.getByRole("alert")).toBeTruthy();
  });
});
