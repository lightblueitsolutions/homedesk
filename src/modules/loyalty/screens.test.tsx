import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { PointsJobCard } from "./ui/PointsJobCard";
import { PointsCard } from "./ui/PointsCard";
import { PointsEnding } from "./ui/PointsEnding";
import { LoyaltySettingsForm } from "./ui/LoyaltySettingsForm";
import type { PointsExpiring, PointsForJob } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const job = (over: Partial<Extract<PointsForJob, { may_use: true }>> = {}): PointsForJob => ({
  is_on: true,
  may_use: true,
  available: 70,
  min_redeem: 0,
  can_send_code: true,
  is_manager: false,
  is_number_pending: false,
  mobile_masked: "91987•••••10",
  lines: [],
  ...over,
});

describe("points on the job sheet", () => {
  it("sends a code, then uses points with it", async () => {
    const sendCode = vi.fn(async () => ({ ok: true as const, data: { otpId: id(5) } }));
    const redeem = vi.fn(async () => ({
      ok: true as const,
      data: { id: id(6), points: 40, left: 30 },
    }));
    const { container } = render(
      <PointsJobCard
        jobId={id(1)}
        data={job()}
        due={40}
        open
        actions={{ sendCode, redeem, giveBack: null, advance: null }}
      />,
    );
    noCheckbox(container);
    expect((screen.getByLabelText(/Points to use/) as HTMLInputElement).value).toBe("40");
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Send code to customer" })),
    );
    expect(sendCode).toHaveBeenCalledOnce();
    fireEvent.change(screen.getByLabelText(/Customer's code/), { target: { value: "123456" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Use points" })));
    expect(redeem.mock.calls[0]).toEqual([
      expect.objectContaining({ jobId: id(1), points: "40", otpId: id(5), code: "123456" }),
    ]);
    expect(screen.getByRole("status").textContent).toMatch(/40 points used/);
  });

  it("never uses more than the bill owes", async () => {
    const redeem = vi.fn();
    render(
      <PointsJobCard
        jobId={id(1)}
        data={job({ can_send_code: false, is_manager: true })}
        due={10}
        open
        actions={{ sendCode: vi.fn(), redeem, giveBack: null, advance: null }}
      />,
    );
    fireEvent.change(screen.getByLabelText(/Points to use/), { target: { value: "20" } });
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: /manager, no code/ })),
    );
    expect(redeem).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toMatch(/more than the bill/);
  });

  it("tells a receptionist to ask a manager when no SMS can be sent", () => {
    render(
      <PointsJobCard
        jobId={id(1)}
        data={job({ can_send_code: false })}
        due={10}
        open
        actions={{ sendCode: vi.fn(), redeem: vi.fn(), giveBack: null, advance: null }}
      />,
    );
    expect(document.body.textContent).toMatch(/Ask a branch manager/);
    expect(screen.queryByRole("button", { name: /Use points/ })).toBeNull();
  });

  it("offers a cancelled job's advance back as points that never expire", async () => {
    const advance = vi.fn(async () => ({ ok: true as const, data: { points: 200 } }));
    const { container } = render(
      <PointsJobCard
        jobId={id(1)}
        data={job({ available: 0 })}
        due={-200}
        open={false}
        actions={{ sendCode: vi.fn(), redeem: vi.fn(), giveBack: null, advance }}
      />,
    );
    expect(container.textContent).toMatch(/200 was paid above the bill/);
    expect(screen.queryByRole("button", { name: "Send code to customer" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Give it back as points" }));
    expect(container.textContent).toMatch(/never expire/);
    fireEvent.change(screen.getByLabelText("Reason"), { target: { value: "Customer asked" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Give as points" }));
    });
    expect(advance).toHaveBeenCalledWith(
      expect.objectContaining({ jobId: id(1), points: "200", reason: "Customer asked" }),
    );
    noCheckbox(container);
  });

  it("shows nothing when loyalty is off", () => {
    const { container } = render(
      <PointsJobCard
        jobId={id(1)}
        data={{ is_on: false }}
        due={10}
        open
        actions={{ sendCode: vi.fn(), redeem: vi.fn(), giveBack: null, advance: null }}
      />,
    );
    expect(container.textContent).toBe("");
  });
});

const expiring = (over: Partial<PointsExpiring> = {}): PointsExpiring => ({
  points: 8,
  on: "2026-11-28",
  number: "919876543210",
  text: null,
  reminded_at: null,
  reminded_by: null,
  no_contact: false,
  ...over,
});

describe("points that are about to end (DL-6418)", () => {
  const linkOf = (name: RegExp) =>
    decodeURIComponent(screen.getByRole("link", { name }).getAttribute("href") ?? "");

  it("lists who loses points, with one tap to remind each in the company's own words", async () => {
    const remind = vi.fn(async () => ({ ok: true as const, data: {} }));
    const { container } = render(
      <PointsEnding
        data={{
          total: 3,
          customers: [
            { id: id(1), name: "Asha", ...expiring({ text: "Own words for Asha" }) },
            { id: id(2), name: "Binu", ...expiring({ number: null }) },
            {
              id: id(3),
              name: "Chitra",
              ...expiring({ reminded_at: "2026-11-23T06:00:00Z", reminded_by: "Reception One" }),
            },
          ],
        }}
        remind={remind}
      />,
    );
    noCheckbox(container);
    expect(screen.getByRole("link", { name: "Asha" }).getAttribute("href")).toBe(
      `/customers/${id(1)}`,
    );
    expect(linkOf(/Remind Asha/)).toBe("https://wa.me/919876543210?text=Own words for Asha");
    expect(linkOf(/Remind Chitra/)).toMatch(/text=Hello, 8 of your loyalty points expire on/);
    expect(screen.queryByRole("link", { name: /Remind Binu/ })).toBeNull();
    expect(container.textContent).toMatch(/No mobile number/);
    expect(container.textContent).toMatch(/Reminded .*Reception One/);
    const link = screen.getByRole("link", { name: /Remind Asha/ });
    link.addEventListener("click", (e) => e.preventDefault());
    await act(async () => fireEvent.click(link));
    expect(remind).toHaveBeenCalledWith(expect.objectContaining({ customerId: id(1) }));
  });

  it("says when the list is longer than shown, and when nobody loses points", () => {
    const { container, rerender } = render(
      <PointsEnding
        data={{ total: 240, customers: [{ id: id(1), name: "Asha", ...expiring() }] }}
        remind={vi.fn()}
      />,
    );
    expect(container.textContent).toMatch(/first 1 of 240/);
    rerender(<PointsEnding data={{ total: 0, customers: [] }} remind={vi.fn()} />);
    expect(container.textContent).toMatch(/Nobody loses points in the next 7 days/);
    rerender(<PointsEnding data={null} remind={vi.fn()} />);
    expect(container.textContent).toMatch(/may see every customer/);
  });
});

describe("points on Customer 360", () => {
  it("offers no reminder to a customer who asked not to be contacted (DL-6428)", () => {
    const { container } = render(
      <PointsCard
        customerId={id(1)}
        whatsAppMobile="919876543210"
        correct={null}
        remind={null}
        data={{
          balance: 20,
          available: 20,
          batches: [],
          expiring: expiring({ no_contact: true, number: null }),
          entries: [],
        }}
      />,
    );
    expect(screen.queryByRole("link", { name: /Remind|WhatsApp/ })).toBeNull();
    expect(container.textContent).toMatch(/This customer asked not to be contacted/);
  });

  it("shows a balance below zero in red with the expiry reminder", () => {
    render(
      <PointsCard
        customerId={id(1)}
        whatsAppMobile="919876543210"
        correct={null}
        remind={null}
        data={{
          balance: -15,
          available: 0,
          batches: [],
          expiring: expiring(),
          entries: [
            {
              id: id(2),
              kind: "reverse",
              points: -20,
              expires_on: null,
              reason: "Pay Later written off",
              created_at: "2026-11-23T06:00:00Z",
              job_id: null,
              job_number: "LS-000001",
            },
          ],
        }}
      />,
    );
    expect(screen.getByText("-15").className).toMatch(/pts-negative/);
    expect(screen.getByRole("link", { name: "Remind on WhatsApp" }).getAttribute("href")).toMatch(
      /^https:\/\/wa\.me\/919876543210\?text=/,
    );
    expect(document.body.textContent).toMatch(/Taken back/);
  });
});

describe("loyalty settings", () => {
  it("uses switches only and sends Never as no months", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: {} }));
    const { container } = render(
      <LoyaltySettingsForm
        initial={{
          is_loyalty_on: false,
          earn_percent: 1,
          no_earn_workspace_ids: [],
          is_earn_on_pay_later: true,
          expiry_months: 12,
          is_voucher_with_points: false,
          min_redeem_points: 0,
        }}
        workspaces={[{ id: id(9), name: "Lab samples" }]}
        save={save}
      />,
    );
    noCheckbox(container);
    fireEvent.click(screen.getByRole("switch", { name: "Loyalty points" }));
    fireEvent.click(screen.getByRole("switch", { name: "Lab samples" }));
    fireEvent.click(screen.getByRole("switch", { name: "Never expire" }));
    await act(async () => fireEvent.submit(screen.getByRole("form", { name: "Loyalty points" })));
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({
        isLoyaltyOn: true,
        noEarnWorkspaceIds: [id(9)],
        neverExpires: true,
      }),
      expect.any(String),
    );
  });
});
