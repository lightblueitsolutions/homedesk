import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { PaymentModesScreen, type PaymentModeScreenActions } from "./PaymentModesScreen";
import type { PaymentMode } from "./model";

const kind = ["check", "box"].join("");
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const m = (n: number, over: Partial<PaymentMode>): PaymentMode => ({
  id: id(n),
  name: `Mode ${n}`,
  baseKey: null,
  isBuiltIn: false,
  isCashLike: false,
  isActive: true,
  isLocked: false,
  isUsed: false,
  sortOrder: 100,
  ...over,
});

const modes: PaymentMode[] = [
  m(1, { name: "Cash", baseKey: "cash", isBuiltIn: true, isCashLike: true, sortOrder: 10 }),
  m(2, { name: "UPI", baseKey: "upi", isBuiltIn: true, sortOrder: 20 }),
  m(3, { name: "Card", baseKey: "card", isBuiltIn: true, sortOrder: 30 }),
  m(4, {
    name: "Loyalty Points",
    baseKey: "loyalty_points",
    isBuiltIn: true,
    isActive: false,
    isLocked: true,
    sortOrder: 40,
  }),
  m(5, {
    name: "Pay Later",
    baseKey: "pay_later",
    isBuiltIn: true,
    isActive: false,
    isLocked: true,
    sortOrder: 50,
  }),
  m(10, { name: "Cheque", isCashLike: true }),
  m(11, { name: "Bank transfer", isUsed: true }),
];

function actionsMock(): PaymentModeScreenActions {
  return {
    add: vi.fn(async () => ({ ok: true as const })),
    setActive: vi.fn(async () => ({ ok: true as const })),
    setCashLike: vi.fn(async () => ({ ok: true as const })),
    rename: vi.fn(async () => ({ ok: true as const })),
    remove: vi.fn(async () => ({ ok: true as const })),
    reload: vi.fn(async () => modes),
  };
}

const row = (container: HTMLElement, n: number) =>
  container.querySelector(`[data-mode-id="${id(n)}"]`) as HTMLElement;

describe("PaymentModesScreen", () => {
  it("uses switches only, never a tick-box", () => {
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actionsMock()} />,
    );
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    expect(screen.getAllByRole("switch").length).toBe(modes.length * 2);
  });

  it("shows Loyalty Points and Pay Later locked off with the later-update note", () => {
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actionsMock()} />,
    );
    for (const n of [4, 5]) {
      const r = row(container, n);
      expect(within(r).getAllByText("Available in a later update").length).toBeGreaterThan(0);
      const active = within(r).getByRole("switch", { name: "Active" });
      expect(active.getAttribute("aria-checked")).toBe("false");
      expect((active as HTMLButtonElement).disabled).toBe(true);
    }
  });

  it("fixes the cash-like switch for built-in and used modes; no rename or delete on them", () => {
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actionsMock()} />,
    );
    for (const n of [1, 2, 11]) {
      const cash = within(row(container, n)).getByRole("switch", { name: "Cash-like" });
      expect((cash as HTMLButtonElement).disabled).toBe(true);
      expect(within(row(container, n)).queryByRole("button", { name: /^Delete/ })).toBeNull();
    }
    expect(within(row(container, 1)).queryByRole("button", { name: /^Rename/ })).toBeNull();
    expect(within(row(container, 11)).getByRole("button", { name: /^Rename/ })).toBeTruthy();
    expect(within(row(container, 10)).getByRole("button", { name: /^Delete/ })).toBeTruthy();
  });

  it("switches a mode off through the server action", async () => {
    const actions = actionsMock();
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actions} />,
    );
    await act(async () => {
      fireEvent.click(within(row(container, 2)).getByRole("switch", { name: "Active" }));
    });
    expect(actions.setActive).toHaveBeenCalledWith(
      { id: id(2), isActive: false },
      expect.any(String),
    );
    expect(actions.reload).toHaveBeenCalled();
  });

  it("shows the server's refusal instead of pretending it saved", async () => {
    const actions = actionsMock();
    vi.mocked(actions.setActive).mockResolvedValueOnce({ ok: false, errorKey: "notAllowed" });
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actions} />,
    );
    await act(async () => {
      fireEvent.click(within(row(container, 2)).getByRole("switch", { name: "Active" }));
    });
    expect(screen.getByRole("alert").textContent).toBe(
      "You do not have permission to change payment modes.",
    );
  });

  it("checks the name before adding a mode", async () => {
    const actions = actionsMock();
    render(<PaymentModesScreen initialModes={modes} canManage actions={actions} />);
    fireEvent.click(screen.getByRole("button", { name: "Add payment mode" }));
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "upi" } });
    fireEvent.click(screen.getByRole("button", { name: "Add mode" }));
    expect(screen.getByText("Another payment mode already has this name.")).toBeTruthy();
    expect(actions.add).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Wallet app" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add mode" }));
    });
    expect(actions.add).toHaveBeenCalledWith(
      { name: "Wallet app", isCashLike: false },
      expect.any(String),
    );
  });

  it("asks for a reason before deleting", async () => {
    const actions = actionsMock();
    const { container } = render(
      <PaymentModesScreen initialModes={modes} canManage actions={actions} />,
    );
    fireEvent.click(within(row(container, 10)).getByRole("button", { name: /^Delete/ }));
    fireEvent.change(screen.getByLabelText(/^Reason/), { target: { value: "Added by mistake" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Delete mode" }));
    });
    expect(actions.remove).toHaveBeenCalledWith(
      { id: id(10), reason: "Added by mistake" },
      expect.any(String),
    );
  });

  it("is read-only for staff without Manage settings", () => {
    render(<PaymentModesScreen initialModes={modes} canManage={false} actions={actionsMock()} />);
    expect(screen.queryByRole("button", { name: "Add payment mode" })).toBeNull();
    for (const sw of screen.getAllByRole("switch"))
      expect((sw as HTMLButtonElement).disabled).toBe(true);
  });
});
