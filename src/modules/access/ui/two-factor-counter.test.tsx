import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { RoleTwoFactor, type RoleTwoFactorValues } from "./TwoFactorPanels";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
afterEach(cleanup);

const show = (more: Partial<RoleTwoFactorValues>) =>
  render(
    <RoleTwoFactor
      roleId="r1"
      initial={{
        mode: "mandatory",
        methods: ["app"],
        remember_days: 7,
        self_off: false,
        backup_codes: true,
        is_super_admin_role: false,
        starts_at: null,
        covered: false,
        my_ways: ["app"],
        my_role_methods: ["app"],
        people: 15,
        people_ready: 12,
        ...more,
      }}
      emailReady
      save={vi.fn()}
      freshStep={{ start: vi.fn(), give: vi.fn() }}
    />,
  );

// Standard 8.1 §5.7 "Set-up counter" (DL-5873).
describe("how many people of a role have set up two-step sign-in", () => {
  it("counts them and leads to the others", () => {
    show({});
    expect(screen.getByText(/12 of 15 people have set it up/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Show who has not" }).getAttribute("href")).toBe(
      "/staff?role=r1&two=missing",
    );
  });

  it("leads to all people of an Optional role, because it is asked of some only", () => {
    show({ mode: "optional" });
    expect(screen.getByRole("link", { name: "Show the people" }).getAttribute("href")).toBe(
      "/staff?role=r1",
    );
  });

  it("has no link when everybody has, and says nothing for a role that does not use it", () => {
    show({ people_ready: 15 });
    expect(screen.getByText(/15 of 15/)).toBeTruthy();
    expect(screen.queryByRole("link")).toBeNull();
    cleanup();
    show({ mode: "off" });
    expect(screen.queryByText(/of 15/)).toBeNull();
  });
});
