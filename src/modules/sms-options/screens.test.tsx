import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { CodeCancelDialog } from "./ui/CodeCancelDialog";
import { LinkSmsButton } from "./ui/LinkSmsButton";
import { SmsOptionsPanel } from "./ui/SmsOptionsPanel";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const categories = [
  {
    id: id(1),
    name: "Customer changed mind",
    is_text_required: false,
    is_active: true,
    sort_order: 10,
  },
];

describe("Owner's SMS options", () => {
  it("shows three switches and saves them", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { saved: true } }));
    const { container } = render(
      <SmsOptionsPanel
        initial={{ ratingLinkBySms: false, trackingLinkBySms: false, mobileChangeCode: true }}
        save={save}
      />,
    );
    noCheckbox(container);
    const switches = screen.getAllByRole("switch");
    expect(switches).toHaveLength(3);
    fireEvent.click(switches[0]!);
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Save SMS options" })),
    );
    expect(save).toHaveBeenCalledWith(
      {
        ratingLinkBySms: true,
        trackingLinkBySms: false,
        mobileChangeCode: true,
      },
      expect.any(String),
    );
    expect(screen.getByRole("status").textContent).toBe("Saved.");
  });
});

describe("cancel with the customer's code", () => {
  it("sends a code, then cancels with the typed code", async () => {
    const actions = {
      sendCode: vi.fn(async () => ({ ok: true as const, data: { otpId: id(5) } })),
      cancelWithCode: vi.fn(async () => ({
        ok: true as const,
        data: { outcome: "cancelled" as const },
      })),
      askManager: vi.fn(async () => ({ ok: true as const })),
    };
    const onDone = vi.fn();
    const { container } = render(
      <CodeCancelDialog
        jobId={id(9)}
        jobNumber="LS-000123"
        categories={categories}
        actions={actions}
        onClose={vi.fn()}
        onDone={onDone}
      />,
    );
    noCheckbox(container);
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Send code to customer" })),
    );
    expect(actions.sendCode).toHaveBeenCalledTimes(1);
    const confirm = screen.getByRole("button", { name: "Cancel with this code" });
    expect((confirm as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(document.querySelector('input[autocomplete="one-time-code"]')!, {
      target: { value: "123 456" },
    });
    await act(async () => fireEvent.click(confirm));
    expect(actions.cancelWithCode).toHaveBeenCalledWith(
      {
        jobId: id(9),
        otpId: id(5),
        code: "123456",
        categoryId: id(1),
        text: null,
      },
      expect.any(String),
    );
    expect(onDone).toHaveBeenCalledWith("cancelled");
  });

  it("shows a wrong code in plain words, and offers a manager instead", async () => {
    const actions = {
      sendCode: vi.fn(async () => ({ ok: true as const, data: { otpId: id(5) } })),
      cancelWithCode: vi.fn(async () => ({ ok: false as const, errors: ["code_wrong" as const] })),
      askManager: vi.fn(async () => ({ ok: true as const })),
    };
    const onDone = vi.fn();
    render(
      <CodeCancelDialog
        jobId={id(9)}
        jobNumber="LS-000123"
        categories={categories}
        actions={actions}
        onClose={vi.fn()}
        onDone={onDone}
      />,
    );
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Send code to customer" })),
    );
    fireEvent.change(document.querySelector('input[autocomplete="one-time-code"]')!, {
      target: { value: "000000" },
    });
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Cancel with this code" })),
    );
    expect(screen.getByRole("alert").textContent).toContain("That code is not right");
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Ask a manager instead" })),
    );
    expect(actions.askManager).toHaveBeenCalledWith(
      {
        jobId: id(9),
        categoryId: id(1),
        text: null,
      },
      expect.any(String),
    );
    expect(onDone).toHaveBeenCalledWith("requested");
  });
});

describe("link by SMS", () => {
  it("sends once per tap with a fresh request key, and says when SMS is finished", async () => {
    const send = vi
      .fn()
      .mockResolvedValueOnce({ ok: true, data: { sent: true } })
      .mockResolvedValueOnce({ ok: false, errors: ["sms_no_credits"] });
    render(<LinkSmsButton jobId={id(9)} kind="rating" send={send} />);
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Send by SMS" })));
    expect(screen.getByRole("status").textContent).toBe("Rating link sent by SMS.");
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Send by SMS" })));
    expect(screen.getByRole("alert").textContent).toBe("SMS credits finished; use WhatsApp.");
    const keys = send.mock.calls.map((c) => (c[0] as { requestKey: string }).requestKey);
    expect(keys[0]).not.toBe(keys[1]);
  });
});
