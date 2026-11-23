import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { collectCheck, type JobPanel, type JobPayment } from "./model";
import { CollectDialog, PaymentChoice } from "./components/CollectDialog";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));

const line = (modeId: string, amount: string) => ({
  key: amount + modeId,
  modeId,
  amount,
  reference: "",
});

describe("collectCheck (the last step adds up exactly, DL-856)", () => {
  it("settles the balance in one mode", () => {
    expect(collectCheck(500, null, [line("cash", "500")])).toMatchObject({
      due: 500,
      left: 0,
      ok: true,
    });
  });
  it("settles it across several modes without rounding drift", () => {
    const r = collectCheck("0.30", null, [line("cash", "0.10"), line("upi", "0.20")]);
    expect(r.left).toBe(0);
    expect(r.ok).toBe(true);
  });
  it("adds an invoice typed at the last step to what is due", () => {
    expect(collectCheck(0, "1200", [line("cash", "1000")])).toMatchObject({
      due: 1200,
      left: 200,
      ok: false,
    });
  });
  it("flags too much, a missing mode and a bad amount", () => {
    expect(collectCheck(100, null, [line("cash", "150")]).left).toBe(-50);
    expect(collectCheck(100, null, [line("", "100")]).badLine).toBe(true);
    expect(collectCheck(100, null, [line("cash", "abc")]).ok).toBe(false);
  });
  it("needs no lines when nothing is due", () => {
    expect(collectCheck(0, null, [])).toMatchObject({ due: 0, ok: true });
  });
});

const panel = {
  job_id: "11111111-1111-4111-8111-111111111111",
  modes: [
    { id: "m-cash", name: "Cash", is_cash_like: true, base_key: "cash" },
    { id: "m-upi", name: "UPI", is_cash_like: false, base_key: "upi" },
  ],
  pay_later: null,
  me: { staff_id: "s", on_job: true },
  collectors: [],
  external_driver: null,
} as unknown as JobPanel;
const payment: JobPayment = {
  job_id: panel.job_id,
  workspace_type: "product_delivery",
  is_advance: false,
  is_advance_default: false,
  can_choose: true,
  can_collect: true,
  needs_invoice: true,
  balance_due: 0,
  paid: 0,
};

describe("CollectDialog", () => {
  it("asks for the invoice, then splits into two modes and saves one request", async () => {
    const action = vi.fn().mockResolvedValue({ ok: true, data: { completed: true } });
    render(
      <CollectDialog
        open
        onClose={() => {}}
        panel={panel}
        payment={payment}
        currency="INR"
        action={action}
      />,
    );
    fireEvent.change(screen.getByLabelText(/invoice number/i), { target: { value: "INV-1" } });
    fireEvent.change(screen.getByLabelText(/invoice amount/i), { target: { value: "500" } });
    fireEvent.change(screen.getAllByLabelText(/^amount/i)[0]!, { target: { value: "200" } });
    fireEvent.click(screen.getByRole("button", { name: /split into another mode/i }));
    expect(screen.getByText(/full amount covered/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /collect .*500.* and complete/i }));
    await vi.waitFor(() => expect(action).toHaveBeenCalledTimes(1));
    const sent = action.mock.calls[0]![0];
    expect(sent.invoiceNumber).toBe("INV-1");
    expect(
      sent.payments.map((p: { modeId: string; amount: string }) => [p.modeId, p.amount]),
    ).toEqual([
      ["m-cash", "200"],
      ["m-upi", "300"],
    ]);
    // The balance the window showed goes with the save, so a stale window is refused (review B1).
    expect(sent.expectedBalance).toBe("0");
    // One line per mode (review N3): both modes are used, so no third line is offered.
    expect(screen.queryByRole("button", { name: /split into another mode/i })).toBeNull();
    const secondLine = screen.getByRole("radiogroup", { name: /of payment 2/i });
    expect(
      (secondLine.querySelector('[role="radio"][aria-checked="false"]') as HTMLButtonElement)
        .disabled,
    ).toBe(true);
  });
  it("books a desk save for an external driver's job to the driver (review B2)", async () => {
    const action = vi.fn().mockResolvedValue({ ok: true, data: { completed: true } });
    render(
      <CollectDialog
        open
        onClose={() => {}}
        panel={
          {
            ...panel,
            collectors: [{ staff_id: "s-desk", name: "Desk", is_me: true, on_job: false }],
            external_driver: { id: "d-1", name: "Ravi" },
          } as unknown as JobPanel
        }
        payment={{ ...payment, needs_invoice: false, balance_due: "400.00" }}
        currency="INR"
        action={action}
      />,
    );
    const who = screen.getByLabelText(/who has the money/i) as HTMLSelectElement;
    expect(who.value).toBe("d:d-1");
    fireEvent.click(screen.getByRole("button", { name: /collect .*400.* and complete/i }));
    await vi.waitFor(() => expect(action).toHaveBeenCalledTimes(1));
    const sent = action.mock.calls[0]![0];
    expect(sent.collectedByDriverId).toBe("d-1");
    expect(sent.collectedByStaffId).toBeNull();
    expect(sent.expectedBalance).toBe("400.00");
  });
  it("starts on the person on the job, and the desk can take it as its own", async () => {
    const action = vi.fn().mockResolvedValue({ ok: true, data: { completed: true } });
    render(
      <CollectDialog
        open
        onClose={() => {}}
        panel={
          {
            ...panel,
            collectors: [
              { staff_id: "s-desk", name: "Desk", is_me: true, on_job: false },
              { staff_id: "s-drv", name: "Anu", is_me: false, on_job: true },
            ],
          } as unknown as JobPanel
        }
        payment={{ ...payment, needs_invoice: false, balance_due: 250 }}
        currency="INR"
        action={action}
      />,
    );
    const who = screen.getByLabelText(/who has the money/i) as HTMLSelectElement;
    expect(who.value).toBe("s:s-drv");
    fireEvent.change(who, { target: { value: "me" } });
    fireEvent.click(screen.getByRole("button", { name: /collect .*250.* and complete/i }));
    await vi.waitFor(() => expect(action).toHaveBeenCalledTimes(1));
    const sent = action.mock.calls[0]![0];
    expect(sent.collectedByStaffId).toBeNull();
    expect(sent.collectedByDriverId).toBeNull();
  });
  it("keeps the save button off until the amount is covered", () => {
    render(
      <CollectDialog
        open
        onClose={() => {}}
        panel={panel}
        payment={{ ...payment, needs_invoice: false, balance_due: 400 }}
        currency="INR"
        action={vi.fn()}
      />,
    );
    fireEvent.change(screen.getAllByLabelText(/^amount/i)[0]!, { target: { value: "100" } });
    expect(screen.getByText(/still to collect/i)).toBeTruthy();
    expect(
      (screen.getByRole("button", { name: /collect .* and complete/i }) as HTMLButtonElement)
        .disabled,
    ).toBe(true);
  });
});

describe("PaymentChoice", () => {
  it("is two radio buttons, Pay on delivery first, never a checkbox", () => {
    const onChange = vi.fn();
    render(<PaymentChoice value={false} onChange={onChange} />);
    expect(screen.queryAllByRole("checkbox")).toHaveLength(0);
    const radios = screen.getAllByRole("radio");
    expect(radios.map((r) => r.textContent)).toEqual(["Pay on delivery", "Advance payment"]);
    expect(radios[0]!.getAttribute("aria-checked")).toBe("true");
    fireEvent.click(radios[1]!);
    expect(onChange).toHaveBeenCalledWith(true);
  });
  it("shows neither as chosen when workspaces disagree (review S2)", () => {
    render(<PaymentChoice value={null} onChange={vi.fn()} />);
    expect(
      screen.getAllByRole("radio").every((r) => r.getAttribute("aria-checked") === "false"),
    ).toBe(true);
  });
});
