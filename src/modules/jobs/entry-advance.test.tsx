import { act, fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { FirstEntryForm } from "./components/FirstEntryForm";
vi.mock("@/core/maps/count-load", () => ({ countMapLoad: () => Promise.resolve() }));

const push = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh: vi.fn(), back: vi.fn() }),
}));

const viewer = {
  staffId: "s",
  isOwner: false,
  permissions: {
    view: true,
    edit: true,
    removeFlag: false,
    changeMobile: false,
    merge: false,
    anonymise: false,
    import: false,
    manageSettings: false,
  },
  label: { singular: "Customer", plural: "Customers" },
  countryCode: "+91",
};
const modes = [
  { id: "m-cash", name: "Cash", is_cash_like: true, base_key: "cash" },
  { id: "m-upi", name: "UPI", is_cash_like: false, base_key: "upi" },
];

function entry(record: () => Promise<{ ok: boolean }>, isLead = false) {
  const submit = vi.fn(async () => ({
    ok: true as const,
    data: { jobs: [{ id: "j1", job_number: "LS-000001" }] },
  }));
  const recordAdvance = vi.fn(record);
  render(
    <FirstEntryForm
      branches={[{ id: "b", name: "Main" }]}
      workspaces={[
        { id: "w", name: "Visits", type: "service", isPendingLeadsOn: isLead, branchIds: ["b"] },
      ]}
      initialWorkspaceId="w"
      today="2026-11-23"
      lastDay="2026-12-07"
      viewer={viewer}
      submit={submit}
      listPeople={async () => []}
      setPaymentChoices={async () => ({ ok: true })}
      takeAdvance={{ modes, record: recordAdvance }}
    />,
  );
  fireEvent.click(screen.getByRole("switch", { name: /number pending/i }));
  fireEvent.click(screen.getByRole("switch", { name: /customer's home/i }));
  fireEvent.change(screen.getByLabelText(/^name/i), { target: { value: "Asha Demo" } });
  fireEvent.change(screen.getByLabelText(/^what is needed/i, { selector: "textarea" }), {
    target: { value: "A visit" },
  });
  return { submit, recordAdvance };
}
const save = () =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name: "Save entry" }));
  });

describe("first entry: the advance is taken in the same form (P1A-178, DL-5707)", () => {
  beforeEach(() => push.mockReset());

  it("asks for amount and mode only once Advance payment is chosen", () => {
    entry(async () => ({ ok: true }));
    expect(screen.queryByLabelText(/advance received now/i)).toBeNull();
    fireEvent.click(screen.getByRole("radio", { name: "Advance payment" }));
    expect(screen.getByLabelText(/advance received now/i)).toBeTruthy();
    expect(screen.getByRole("radio", { name: "Cash" })).toBeTruthy();
  });
  it("records it on the order just saved", async () => {
    const { recordAdvance } = entry(async () => ({ ok: true }));
    fireEvent.click(screen.getByRole("radio", { name: "Advance payment" }));
    fireEvent.change(screen.getByLabelText(/advance received now/i), { target: { value: "300" } });
    fireEvent.click(screen.getByRole("radio", { name: "UPI" }));
    await save();
    expect(recordAdvance).toHaveBeenCalledWith(
      expect.objectContaining({ jobId: "j1", modeId: "m-upi", amount: "300" }),
    );
    expect(push).toHaveBeenCalledWith("/jobs/j1?created=1");
  });
  it("may be left empty, and stops on an amount that is not valid", async () => {
    const { submit, recordAdvance } = entry(async () => ({ ok: true }));
    fireEvent.click(screen.getByRole("radio", { name: "Advance payment" }));
    fireEvent.change(screen.getByLabelText(/advance received now/i), { target: { value: "0" } });
    await save();
    expect(submit).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/advance received now/i), { target: { value: "" } });
    await save();
    expect(submit).toHaveBeenCalledTimes(1);
    expect(recordAdvance).not.toHaveBeenCalled();
  });
  it("keeps the order and says so when the advance was refused", async () => {
    entry(async () => ({ ok: false }));
    fireEvent.click(screen.getByRole("radio", { name: "Advance payment" }));
    fireEvent.change(screen.getByLabelText(/advance received now/i), { target: { value: "300" } });
    await save();
    expect(push).toHaveBeenCalledWith("/jobs/j1?created=1&advance=not_saved");
  });
  it("is not asked for a request that is first confirmed as a lead", () => {
    entry(async () => ({ ok: true }), true);
    fireEvent.click(screen.getByRole("radio", { name: "Advance payment" }));
    expect(screen.queryByLabelText(/advance received now/i)).toBeNull();
    expect(screen.getByText(/take the advance once the request is confirmed/i)).toBeTruthy();
  });
});
