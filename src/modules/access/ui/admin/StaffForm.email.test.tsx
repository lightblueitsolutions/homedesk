import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { StaffForm } from "./StaffForm";
import en from "@/locales/en/access.json";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const form = (baseKey: string, canChangeEmail: boolean, email: string | null) =>
  render(
    <StaffForm
      initial={{
        id: "s1",
        fullName: "Person One",
        username: "person.one",
        mobile: "+919000000006",
        email,
        roleId: "r1",
        branchIds: ["b1"],
        joinedOn: null,
        isIncentiveApprovalNeeded: false,
        incentiveApproverStaffId: null,
      }}
      roles={[{ id: "r1", name: "Role", isAssignable: true, isActive: true, baseKey }]}
      branches={[{ id: "b1", name: "Main" }]}
      approvers={null}
      isOwner
      canChangeEmail={canChangeEmail}
      phoneCountryCode="IN"
      save={vi.fn()}
    />,
  );
const box = () => screen.getByLabelText(/^Email/) as HTMLInputElement;

// Standard 8.1 §5.6 (DL-5941).
describe("the email on the staff page", () => {
  it("is locked for an Owner, and says how to move to a new one", () => {
    form("owner", false, "owner@test.invalid");
    expect(box().disabled).toBe(true);
    expect(screen.getByText(en.admin.staff.emailOwner)).toBeTruthy();
  });
  it("is open for an Owner who has none yet", () => {
    form("owner", true, null);
    expect(box().disabled).toBe(false);
    expect(screen.getByText(en.admin.staff.emailOwnerFirst)).toBeTruthy();
  });
  it("says who may change it for everybody else", () => {
    form("field_staff", false, "field@test.invalid");
    expect(box().disabled).toBe(true);
    expect(screen.getByText(en.admin.staff.emailLocked)).toBeTruthy();
  });
});
