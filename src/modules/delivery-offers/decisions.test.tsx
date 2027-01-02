import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import type { CustomerOffers, Entitlement, JobOffers, OffersSettings } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { FreeDeliveryCard } = await import("./ui/FreeDeliveryCard");
const { JobOffersCard } = await import("./ui/JobOffersCard");
const { OffersSettingsScreen } = await import("./ui/OffersSettingsScreen");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const press = (name: string) =>
  act(async () => fireEvent.click(screen.getByRole("button", { name })));
const flip = (name: string) =>
  act(async () => fireEvent.click(screen.getByRole("switch", { name })));
const ok = () => vi.fn<(...sent: unknown[]) => Promise<{ ok: true }>>(async () => ({ ok: true }));
const no = (error: string) => ({ ok: false as const, errors: [error] }) as never;

beforeEach(() => refresh.mockClear());

const gift = (over: Partial<Entitlement> = {}): Entitlement => ({
  id: id(5),
  workspace_ids: [id(1)],
  workspace_names: ["Pharmacy"],
  ends_at: null,
  reason: "Regular customer",
  created_at: "2026-11-01T05:00:00Z",
  created_by_name: "Asha",
  removed_at: null,
  removed_reason: null,
  removed_by_name: null,
  is_active: true,
  ...over,
});
const customer = (over: Partial<CustomerOffers> = {}): CustomerOffers => ({
  can_manage: true,
  workspaces: [
    { id: id(1), name: "Pharmacy" },
    { id: id(2), name: "Lab" },
  ],
  entitlements: [gift()],
  ...over,
});

describe("taking free delivery away", () => {
  it("sends the reason, stays open when refused, and closes once it is done", async () => {
    const remove = ok();
    remove.mockResolvedValueOnce(no("reason_required"));
    render(
      <FreeDeliveryCard customerId={id(9)} data={customer()} actions={{ add: ok(), remove }} />,
    );
    await press("Remove");
    const dialog = () => screen.queryByRole("dialog");
    const buttons = () => screen.getAllByRole("button", { name: "Remove" });
    await act(async () => fireEvent.click(buttons().at(-1)!));
    expect(screen.getByRole("alert").textContent).toMatch(/Give the reason/);
    expect(refresh).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/^Reason for removing/), {
      target: { value: "Moved away" },
    });
    await act(async () => fireEvent.click(buttons().at(-1)!));
    expect(remove.mock.calls.at(-1)![0]).toEqual({ entitlementId: id(5), reason: "Moved away" });
    expect(dialog()).toBeNull();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("keeps the history readable, and offers nothing to remove once it ended", () => {
    render(
      <FreeDeliveryCard
        customerId={id(9)}
        data={customer({
          entitlements: [
            gift({
              id: id(6),
              is_active: false,
              removed_at: "2026-11-05T05:00:00Z",
              removed_by_name: "Binu",
              removed_reason: "Mistake",
            }),
            gift({ id: id(7), is_active: false, ends_at: "2026-11-04T05:00:00Z" }),
          ],
        })}
        actions={{ add: ok(), remove: ok() }}
      />,
    );
    expect(screen.getByText("Removed by Binu: Mistake")).toBeTruthy();
    expect(screen.getByText("Removed")).toBeTruthy();
    expect(screen.getByText("Ended")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
  });

  it("offers no removal to somebody who may only look", () => {
    render(
      <FreeDeliveryCard
        customerId={id(9)}
        data={customer({ can_manage: false })}
        actions={{ add: ok(), remove: ok() }}
      />,
    );
    expect(screen.getByText("Active")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
  });
});

it("gives free delivery only in the workspaces that are still switched on, also by Enter", async () => {
  const add = ok();
  render(<FreeDeliveryCard customerId={id(9)} data={customer()} actions={{ add, remove: ok() }} />);
  await press("Give free delivery");
  await flip("Pharmacy");
  await flip("Lab");
  await flip("Pharmacy");
  fireEvent.change(screen.getByLabelText(/^Reason/), { target: { value: "Late last week" } });
  await act(async () => fireEvent.submit(document.getElementById("dof-add-form")!));
  expect(add.mock.calls.map((c) => c[0])).toEqual([
    {
      customerId: id(9),
      workspaceIds: [id(2)],
      endsAt: null,
      reason: "Late last week",
      requestKey: expect.any(String),
    },
  ]);
  expect(screen.queryByRole("dialog")).toBeNull();
});

const job = (over: Partial<JobOffers> = {}): JobOffers => ({
  job_id: id(1),
  is_urgent: false,
  surcharge: 0,
  bill_surcharge: 0,
  workspace_surcharge: 0,
  is_open: true,
  can_set_urgent: true,
  free_delivery: false,
  promised_minutes: 120,
  compensation: null,
  ...over,
});
const late = {
  id: id(3),
  kind: "voucher" as const,
  points: null,
  voucher_name: "Sorry 50",
  late_minutes: 35,
  status: "suggested" as const,
  decided_at: null,
  decided_by_name: null,
  can_decide: true,
};

describe("a late order's compensation", () => {
  it("is given as it was suggested when it is approved", async () => {
    const decideCompensation = ok();
    render(
      <JobOffersCard
        data={job({ can_set_urgent: false, compensation: late })}
        currency="INR"
        actions={{ setUrgent: ok(), decideCompensation }}
      />,
    );
    await press("Approve and give");
    expect(decideCompensation.mock.calls.map((c) => c[0])).toEqual([
      { compensationId: id(3), approve: true, reason: null },
    ]);
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("is declined with a reason, and stays to be decided when that is refused", async () => {
    const decideCompensation = ok();
    decideCompensation.mockResolvedValueOnce(no("already_decided"));
    render(
      <JobOffersCard
        data={job({ compensation: late })}
        currency="INR"
        actions={{ setUrgent: ok(), decideCompensation }}
      />,
    );
    await press("Decline");
    fireEvent.change(screen.getByLabelText(/^Reason for declining/), {
      target: { value: "Customer asked for later" },
    });
    await press("Decline compensation");
    expect(screen.getByRole("dialog")).toBeTruthy();
    expect(screen.getAllByRole("alert")[0]!.textContent).toMatch(/already decided/);
    expect(refresh).not.toHaveBeenCalled();
    await press("Decline compensation");
    expect(decideCompensation.mock.calls.at(-1)![0]).toEqual({
      compensationId: id(3),
      approve: false,
      reason: "Customer asked for later",
    });
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("is not decided by opening the question and going back", async () => {
    const decideCompensation = ok();
    render(
      <JobOffersCard
        data={job({ compensation: late })}
        currency="INR"
        actions={{ setUrgent: ok(), decideCompensation }}
      />,
    );
    await press("Decline");
    await press("Cancel");
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(decideCompensation).not.toHaveBeenCalled();
  });

  it("says who decided it, or that it was given automatically", () => {
    const actions = { setUrgent: ok(), decideCompensation: ok() };
    const given = { ...late, status: "given" as const, can_decide: false };
    const { rerender } = render(
      <JobOffersCard
        data={job({ compensation: { ...given, decided_by_name: "Asha" } })}
        currency="INR"
        actions={actions}
      />,
    );
    expect(screen.getByText("Given by Asha")).toBeTruthy();
    expect(screen.getByText("Voucher: Sorry 50")).toBeTruthy();
    rerender(
      <JobOffersCard data={job({ compensation: given })} currency="INR" actions={actions} />,
    );
    expect(screen.getByText("Given automatically")).toBeTruthy();
  });
});

describe("the urgent switch", () => {
  it("has no card on an order with nothing to say or to change", () => {
    const { container } = render(
      <JobOffersCard
        data={job({ can_set_urgent: false })}
        currency="INR"
        actions={{ setUrgent: ok(), decideCompensation: ok() }}
      />,
    );
    expect(container.innerHTML).toBe("");
  });

  it("asks for the reason when the amount is hidden from this person: there may be one", async () => {
    const setUrgent = ok();
    render(
      <JobOffersCard
        data={job({ is_urgent: true, surcharge: null })}
        currency="INR"
        actions={{ setUrgent, decideCompensation: ok() }}
      />,
    );
    await flip("Urgent");
    expect(screen.getByRole("dialog")).toBeTruthy();
    await press("Cancel");
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(setUrgent).not.toHaveBeenCalled();
  });

  it("goes off at once when there is no surcharge to take away", async () => {
    const setUrgent = ok();
    render(
      <JobOffersCard
        data={job({ is_urgent: true, surcharge: 0 })}
        currency="INR"
        actions={{ setUrgent, decideCompensation: ok() }}
      />,
    );
    await flip("Urgent");
    expect(setUrgent.mock.calls[0]![0]).toMatchObject({ isUrgent: false, reason: null });
  });

  it("tells the person when a new order could not be marked urgent", () => {
    render(
      <JobOffersCard
        data={job({ can_set_urgent: false })}
        currency="INR"
        urgentNotSaved
        actions={{ setUrgent: ok(), decideCompensation: ok() }}
      />,
    );
    expect(screen.getByRole("alert").textContent).toMatch(/could not be marked urgent/);
  });
});

describe("a workspace's promise and compensation", () => {
  const settings: OffersSettings = {
    can_edit: true,
    is_loyalty_on: true,
    vouchers: [{ id: id(8), name: "Sorry 50" }],
    workspaces: [
      {
        workspace_id: id(1),
        name: "Pharmacy",
        promised_minutes: 120,
        compensation_kind: "none",
        compensation_points: null,
        compensation_voucher_id: null,
        needs_approval: true,
        urgent_surcharge_amount: 0,
      },
    ],
  };

  it("stops a wrong promise and a missing voucher before asking the database", async () => {
    const save = ok();
    render(<OffersSettingsScreen settings={settings} save={save} />);
    fireEvent.change(screen.getByLabelText(/^Promised time/), { target: { value: "2" } });
    await press("Voucher");
    await press("Save");
    expect(save).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toMatch(/whole number from 5 to 10,080/);
    expect(screen.getByRole("alert").textContent).toMatch(/Choose one of your vouchers/);
    fireEvent.change(screen.getByLabelText(/^Promised time/), { target: { value: "90" } });
    fireEvent.change(screen.getByLabelText(/^Voucher to give/), { target: { value: id(8) } });
    await flip("Needs approval by a branch manager");
    await press("Save");
    expect(save.mock.calls[0]![0]).toMatchObject({
      workspaceId: id(1),
      promisedMinutes: "90",
      compensationKind: "voucher",
      compensationVoucherId: id(8),
      needsApproval: false,
    });
  });
});
