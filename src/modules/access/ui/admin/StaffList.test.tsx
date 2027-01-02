import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { StaffList } from "./StaffList";
import type { StaffRow, TwoFactorStatus } from "../../admin-model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
afterEach(cleanup);

const person = (id: string, fullName: string, twoFactor: TwoFactorStatus | null): StaffRow => ({
  id,
  fullName,
  username: fullName.toLowerCase(),
  mobile: "9000000001",
  roleId: "r1",
  roleName: "Front desk",
  status: "active",
  hasSignIn: true,
  branchIds: [],
  liveSessions: 0,
  lastSignedInAt: null,
  twoFactor,
});
const show = (more: Partial<React.ComponentProps<typeof StaffList>> = {}) =>
  render(
    <StaffList
      rows={[
        person("1", "Asha", "not_required"),
        person("2", "Binu", "set_up"),
        person("3", "Chitra", "not_set_up"),
        person("4", "Devi", "overdue"),
      ]}
      branches={[]}
      roles={[{ id: "r1", name: "Front desk" }]}
      canAdd
      isOwner
      {...more}
    />,
  );
const names = () =>
  screen.getAllByRole("listitem").map((li) => within(li).getAllByRole("link")[0]!.textContent);

// Standard 8.1 §7.2 (DL-5873).
describe("two-step sign-in in the staff list", () => {
  it("shows the state of each person", () => {
    show();
    const rows = screen.getAllByRole("listitem");
    expect(
      rows.map(
        (r) => within(r).getByText(/^(Not required|Set up|Not set up|Overdue)$/).textContent,
      ),
    ).toEqual(["Not required", "Set up", "Not set up", "Overdue"]);
  });

  it("filters by it", () => {
    show();
    fireEvent.change(screen.getByLabelText("Two-step sign-in"), { target: { value: "overdue" } });
    expect(names()).toEqual(["Devi"]);
    fireEvent.change(screen.getByLabelText("Two-step sign-in"), { target: { value: "missing" } });
    expect(names()).toEqual(["Chitra", "Devi"]);
  });

  it("opens on the people of a role who have not set it up, from the role page", () => {
    show({ initialTwoFactor: "missing", initialRoleId: "r1" });
    expect(names()).toEqual(["Chitra", "Devi"]);
    expect((screen.getByLabelText("Role") as HTMLSelectElement).value).toBe("r1");
  });

  it("says nothing of it when it could not be read", () => {
    show({ rows: [person("1", "Asha", null)] });
    expect(screen.queryByText("Not required", { selector: "li *" })).toBeNull();
  });
});
