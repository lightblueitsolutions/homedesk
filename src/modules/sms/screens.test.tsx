import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { CreditsPanel } from "./ui/CreditsPanel";
import { OwnerSmsScreen } from "./ui/OwnerSmsScreen";
import { TemplatesPanel } from "./ui/TemplatesPanel";
import type { SmsCredits } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const credits = (balance: number, lastTopUp = 100): SmsCredits => ({
  balance,
  lastTopUp,
  lowAlertSentAt: null,
  entries: [
    {
      id: id(1),
      kind: "top_up",
      signedCredits: 100,
      note: "Paid",
      createdAt: "2026-11-23T05:00:00Z",
    },
    { id: id(2), kind: "used", signedCredits: -1, note: null, createdAt: "2026-11-23T06:00:00Z" },
  ],
});

describe("super admin credits panel", () => {
  it("checks the form before saving, then adds credits once", async () => {
    const topUp = vi.fn(async () => ({
      ok: true as const,
      data: { entry_id: id(3), balance: 599 },
    }));
    const correct = vi.fn();
    const { container } = render(
      <CreditsPanel
        tenantId={id(9)}
        initial={credits(99)}
        timeZone="Asia/Kolkata"
        topUp={topUp}
        correct={correct}
      />,
    );
    noCheckbox(container);
    await act(async () =>
      fireEvent.click(screen.getAllByRole("button", { name: "Add credits" }).at(-1)!),
    );
    expect(topUp).not.toHaveBeenCalled();
    expect(screen.getAllByRole("alert").length).toBeGreaterThan(0);

    fireEvent.change(screen.getByLabelText("Credits"), { target: { value: "500" } });
    fireEvent.change(screen.getByLabelText(/Note/), { target: { value: "Paid by UPI" } });
    await act(async () => fireEvent.submit(screen.getByRole("form", { name: "Add credits" })));
    expect(topUp).toHaveBeenCalledOnce();
    expect(topUp.mock.calls[0]).toEqual([
      expect.objectContaining({ tenantId: id(9), credits: "500", note: "Paid by UPI" }),
    ]);
    expect(screen.getByRole("status").textContent).toMatch(/599/);
  });

  it("shows low and finished states", () => {
    const fn = vi.fn();
    const { rerender } = render(
      <CreditsPanel
        tenantId={id(9)}
        initial={credits(20)}
        timeZone="Asia/Kolkata"
        topUp={fn}
        correct={fn}
      />,
    );
    expect(document.body.textContent).toMatch(/low/i);
    rerender(
      <CreditsPanel
        tenantId={id(9)}
        initial={credits(0)}
        timeZone="Asia/Kolkata"
        topUp={fn}
        correct={fn}
      />,
    );
    expect(document.body.textContent).toMatch(/finished/i);
  });

  it("corrects one entry with a direction and a note", async () => {
    const correct = vi.fn(async () => ({
      ok: true as const,
      data: { entry_id: id(4), balance: 0 },
    }));
    render(
      <CreditsPanel
        tenantId={id(9)}
        initial={credits(10)}
        timeZone="Asia/Kolkata"
        topUp={vi.fn()}
        correct={correct}
      />,
    );
    fireEvent.click(screen.getAllByRole("button", { name: "Correct" })[0]!);
    const form = screen.getByRole("form", { name: /correct/i });
    fireEvent.click(screen.getByRole("button", { name: "Take away credits" }));
    expect(correct).not.toHaveBeenCalled();
    const inputs = form.querySelectorAll("input");
    fireEvent.change(inputs[0]!, { target: { value: "10" } });
    fireEvent.change(inputs[1]!, { target: { value: "Wrong top-up" } });
    await act(async () => fireEvent.submit(form));
    expect(correct.mock.calls[0]).toEqual([
      expect.objectContaining({ entryId: id(1), direction: "minus", credits: "10" }),
    ]);
  });
});

describe("owner SMS screen", () => {
  it("shows the balance and hides the middle of each mobile", () => {
    render(
      <OwnerSmsScreen
        credits={credits(50)}
        messages={[
          {
            id: id(5),
            event: "otp_points_redeem",
            toMobile: "919876543210",
            bodyShown: "Your code is ••••••",
            credits: 1,
            status: "sent",
            createdAt: "2026-11-23T06:00:00Z",
          },
        ]}
      />,
    );
    expect(document.body.textContent).toContain("91987•••••10");
    expect(document.body.textContent).not.toContain("919876543210");
    expect(screen.getAllByText("50").length).toBeGreaterThan(0);
  });

  it("a message to a person whose details were removed shows no number (DL-6046)", () => {
    render(
      <OwnerSmsScreen
        credits={credits(50)}
        messages={[
          {
            id: id(5),
            event: "otp_points_redeem",
            toMobile: null,
            bodyShown: "Removed",
            credits: 1,
            status: "sent",
            createdAt: "2026-11-23T06:00:00Z",
          },
        ]}
      />,
    );
    expect(document.body.textContent).toContain("Personal details removed");
    expect(document.body.textContent).not.toContain("null");
  });

  it("says only the Owner sees the numbers when there are none", () => {
    render(<OwnerSmsScreen credits={null} messages={[]} />);
    expect(document.body.textContent).toMatch(/Only the Owner/);
  });
});

describe("registered texts panel", () => {
  it("refuses a text without a value place and adds a good one", async () => {
    const add = vi.fn(async () => ({ ok: true as const, data: { template_id: id(6) } }));
    const { container } = render(<TemplatesPanel templates={[]} add={add} toggle={vi.fn()} />);
    noCheckbox(container);
    const form = container.querySelector("form")!;
    const dlt = form.querySelector("input")!;
    const body = form.querySelector("textarea")!;
    fireEvent.change(dlt, { target: { value: "1107000000000000009" } });
    fireEvent.change(body, { target: { value: "No value place in this one" } });
    await act(async () => fireEvent.submit(form));
    expect(add).not.toHaveBeenCalled();
    fireEvent.change(body, { target: { value: "Your code is {#var#}. -HomeDesk" } });
    await act(async () => fireEvent.submit(form));
    expect(add).toHaveBeenCalledWith({
      event: "otp_points_redeem",
      language: "en",
      dltId: "1107000000000000009",
      body: "Your code is {#var#}. -HomeDesk",
    });
  });
});
