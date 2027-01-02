import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { OtpCard } from "./OtpCard";
import {
  MyTwoFactor,
  RoleTwoFactor,
  type RoleTwoFactorValues,
  type TwoFactorState,
} from "./TwoFactorPanels";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const values = (more: Partial<RoleTwoFactorValues> = {}): RoleTwoFactorValues => ({
  mode: "off",
  methods: ["app", "email"],
  remember_days: 7,
  self_off: false,
  backup_codes: true,
  is_super_admin_role: false,
  starts_at: null,
  covered: false,
  my_ways: ["app"],
  my_role_methods: ["app", "email"],
  people: 0,
  people_ready: 0,
  ...more,
});
const mine: TwoFactorState = {
  mode: "mandatory",
  applies: false,
  role_methods: ["email"],
  methods: ["email"],
  user_on: false,
  locked: false,
  remember_days: 7,
  self_off: false,
  may_turn_on: false,
  may_turn_off: false,
  has_app: false,
  is_super_admin: false,
  backup_codes: false,
  backup_codes_left: 0,
  blocked: false,
  starts_at: null,
};
const role = (more: Partial<RoleTwoFactorValues> = {}, startsAt?: string) => {
  const save = vi.fn(() => Promise.resolve({ ok: true as const, data: null }));
  render(
    <RoleTwoFactor
      roleId="r1"
      initial={values(more)}
      startsAt={startsAt}
      emailReady
      save={save}
      freshStep={{ start: vi.fn(), give: vi.fn() }}
    />,
  );
  return save;
};
const mode = () => screen.getByLabelText("Two-step sign-in") as HTMLSelectElement;
const saveButton = () => screen.getByRole("button", { name: /Save/ }) as HTMLButtonElement;

// Standard 8.1 §5.7 (DL-5943).
describe("a role becomes Mandatory", () => {
  it("asks for the grace period, 7 days at first, and saves it", async () => {
    const save = role();
    expect(screen.queryByLabelText("When it starts")).toBeNull();
    fireEvent.change(mode(), { target: { value: "mandatory" } });
    const grace = screen.getByLabelText("When it starts") as HTMLSelectElement;
    expect(grace.value).toBe("7");
    expect(grace.options).toHaveLength(15);
    expect(grace.options[0]!.textContent).toBe("Now");
    expect(grace.options[1]!.textContent).toBe("In 1 day");
    fireEvent.change(grace, { target: { value: "0" } });
    fireEvent.click(saveButton());
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith(
        expect.objectContaining({ mode: "mandatory", graceDays: 0 }),
      ),
    );
  });
  it("shows the date of a role that is Mandatory already, and does not offer to move it", () => {
    role({ mode: "mandatory", starts_at: "2027-01-03T10:00:00Z" }, "3 Jan 2027, 3:30 PM");
    expect(screen.getByText(/It starts on 3 Jan 2027, 3:30 PM/)).toBeTruthy();
    expect(screen.queryByLabelText("When it starts")).toBeNull();
  });
  it("sends a Super Admin without two-factor of their own to set it up first", () => {
    role({ my_ways: [] });
    expect(saveButton().disabled).toBe(false);
    fireEvent.change(mode(), { target: { value: "mandatory" } });
    expect(saveButton().disabled).toBe(true);
    expect(screen.getByRole("link", { name: "Set it up in My profile" }).getAttribute("href")).toBe(
      "/me#two-step",
    );
  });
  it("lets a Super Admin role with email codes only become Mandatory once the app is allowed on the form", () => {
    role({
      is_super_admin_role: true,
      mode: "optional",
      methods: ["email"],
      my_role_methods: ["email"],
    });
    fireEvent.change(mode(), { target: { value: "mandatory" } });
    expect(saveButton().disabled).toBe(true);
    expect(screen.getByText(/You use the authenticator app, so allow it/)).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: /Authenticator app/ }));
    expect(saveButton().disabled).toBe(false);
  });
  it("keeps the Super Admin role Mandatory while another role is", () => {
    role({ mode: "mandatory", is_super_admin_role: true, covered: true });
    expect(mode().disabled).toBe(true);
    expect(screen.getByText(/stays Mandatory while another role is/)).toBeTruthy();
  });
  it("asks for a Super Admin role that is not covered yet to be made Mandatory", () => {
    role({ mode: "off", is_super_admin_role: true, covered: true });
    expect(mode().disabled).toBe(false);
    expect(screen.queryByText(/stays Mandatory while another role is/)).toBeNull();
    expect(screen.getByText(/Another role is Mandatory already/)).toBeTruthy();
  });
  it("offers the app to a Super Admin whose role names email codes only", () => {
    const none = vi.fn();
    render(
      <MyTwoFactor
        state={{ ...mine, is_super_admin: true }}
        setOn={none}
        start={none}
        confirm={none}
        makeCodes={none}
        freshStep={{ start: vi.fn(), give: vi.fn() }}
      />,
    );
    expect(screen.getByRole("button", { name: "Set up authenticator app" })).toBeTruthy();
    cleanup();
    render(
      <MyTwoFactor
        state={mine}
        setOn={none}
        start={none}
        confirm={none}
        makeCodes={none}
        freshStep={{ start: vi.fn(), give: vi.fn() }}
      />,
    );
    expect(screen.queryByRole("button", { name: "Set up authenticator app" })).toBeNull();
  });
});

describe("an open session that is asked for an email code", () => {
  it("sends no code until the person asks for it", () => {
    render(<OtpCard mode="session" notSentYet />);
    expect(screen.queryByLabelText("Digit 1 of 6")).toBeNull();
    expect(screen.getByRole("button", { name: "Email me the code" })).toBeTruthy();
  });
  it("then shows the boxes", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(() => Promise.resolve(new Response(JSON.stringify({ ok: true }), { status: 200 }))),
    );
    render(<OtpCard mode="session" notSentYet />);
    fireEvent.click(screen.getByRole("button", { name: "Email me the code" }));
    expect(await screen.findByLabelText("Digit 1 of 6")).toBeTruthy();
    expect(fetch).toHaveBeenCalledWith("/api/auth/code/resend", expect.anything());
    vi.unstubAllGlobals();
  });
});
