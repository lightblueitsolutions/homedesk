import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { StaffForm, type StaffFormInitial } from "./StaffForm";
import type { ApproverChoices } from "../../admin-model";
import en from "@/locales/en/access.json";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const person: StaffFormInitial = {
  id: "s1",
  fullName: "Field One",
  username: "field.one",
  mobile: "+919000000006",
  email: null,
  roleId: "r1",
  branchIds: ["b1"],
  joinedOn: null,
  isIncentiveApprovalNeeded: true,
  incentiveApproverStaffId: "a2",
};
const choices = (can_change: boolean): ApproverChoices => ({
  can_change,
  current: "a2",
  people: can_change
    ? [
        { id: "a1", name: "Manager One", can_approve: true },
        { id: "a2", name: "Manager Two", can_approve: false },
      ]
    : [{ id: "a2", name: "Manager Two", can_approve: true }],
});
const form = (isOwner: boolean, approvers: ApproverChoices | null, over = {}) =>
  render(
    <StaffForm
      initial={{ ...person, ...over }}
      roles={[{ id: "r1", name: "Field staff", isAssignable: true, isActive: true }]}
      branches={[{ id: "b1", name: "Main" }]}
      approvers={approvers}
      isOwner={isOwner}
      phoneCountryCode="IN"
      save={vi.fn()}
    />,
  );

describe("Incentive approver on the staff page", () => {
  it("offers the Owner the people who may approve, and marks one who no longer can", () => {
    form(true, choices(true));
    const list = screen.getByLabelText(/Incentive approver/) as HTMLSelectElement;
    expect(
      Array.from(list.options)
        .map((o) => o.text)
        .slice(1),
    ).toEqual(["Manager One", "Manager Two (can no longer approve)"]);
    expect(list.value).toBe("a2");
  });

  it("shows a manager who it is, without a way to change it", () => {
    form(false, choices(false));
    expect(screen.getByText("Incentive approver: Manager Two")).toBeTruthy();
    expect(screen.getByText(en.admin.staff.approverOwnerOnly)).toBeTruthy();
    expect(screen.queryByLabelText(/Incentive approver/)).toBeNull();
  });

  it("says when no approval is needed", () => {
    form(false, choices(false), { isIncentiveApprovalNeeded: false });
    expect(screen.getByText(en.admin.staff.approvalOff)).toBeTruthy();
  });
});
