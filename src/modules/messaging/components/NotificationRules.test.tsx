import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { NotificationRules } from "./NotificationRules";
import { buildNotificationSettings } from "../server/notification-settings";

vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("@/modules/sms/server/gateway", () => ({ isSmsConfigured: () => false }));

function open(event: string) {
  render(
    <NotificationRules
      view={buildNotificationSettings(
        [],
        [],
        { push: true, email: false },
        { push: true, email: true, sms: false },
      )}
      mayManage
      isOwner
      screens={[]}
      saveSwitch={vi.fn()}
      saveText={vi.fn()}
    />,
  );
  fireEvent.click(screen.getByRole("button", { name: new RegExp(event) }));
  return within(screen.getByRole("region", { name: "Email" }));
}

// Standard 8.1 §11.3 (DL-5871).
describe("the email of a notice", () => {
  it("has no switch when it is about the safety of the person's own account", () => {
    const email = open("My two-step sign-in was reset");
    expect(email.getByText("Always on")).toBeTruthy();
    expect(email.queryByRole("switch")).toBeNull();
    // The company's email switch is off, and that does not hold this one back.
    expect(email.queryByText(/switched off for the whole company/)).toBeNull();
    cleanup();
  });

  it("has one for every other alert", () => {
    const email = open("My role changed");
    expect(email.getByRole("switch")).toBeTruthy();
    expect(email.queryByText("Always on")).toBeNull();
    expect(email.getByText(/switched off for the whole company/)).toBeTruthy();
    cleanup();
  });
});
