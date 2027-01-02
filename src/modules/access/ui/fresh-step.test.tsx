import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import {
  MyTwoFactor,
  RoleTwoFactor,
  type RoleTwoFactorValues,
  type TwoFactorState,
} from "./TwoFactorPanels";
import type { AdminResult } from "../admin-model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
afterEach(cleanup);

const initial: RoleTwoFactorValues = {
  mode: "mandatory",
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
};
const ok = { ok: true as const, data: null };
const no = (key: string) => ({ ok: false as const, errors: [key] }) as AdminResult<unknown>;

function show(how: "app" | "email", given: AdminResult<unknown>[] = [ok], orEmail = false) {
  const save = vi
    .fn<() => Promise<AdminResult<unknown>>>()
    .mockResolvedValueOnce(no("fresh_step_needed"))
    .mockResolvedValue(ok);
  const start = vi.fn(async (by?: "email") => ({
    ok: true as const,
    data: { how: by ?? how, orEmail: by ? false : orEmail },
  }));
  const give = vi.fn<(how: string, code: string) => Promise<AdminResult<unknown>>>();
  for (const g of given) give.mockResolvedValueOnce(g);
  render(
    <RoleTwoFactor
      roleId="r1"
      initial={initial}
      emailReady
      save={save}
      freshStep={{ start, give }}
    />,
  );
  fireEvent.change(screen.getByLabelText("Two-step sign-in"), { target: { value: "optional" } });
  fireEvent.click(screen.getByRole("button", { name: /Save/ }));
  return { save, start, give };
}
const code = async () => (await screen.findByLabelText("6-digit code")) as HTMLInputElement;
const confirm = () => screen.getByRole("button", { name: "Confirm" }) as HTMLButtonElement;

// Standard 8.1 §5.7 (DL-5872).
describe("making two-step sign-in weaker", () => {
  it("asks for the app code, then saves what was chosen", async () => {
    const { save, give } = show("app");
    fireEvent.change(await code(), { target: { value: "123456" } });
    expect(screen.getByText(/authenticator app and enter/)).toBeTruthy();
    fireEvent.click(confirm());
    await waitFor(() => expect(save).toHaveBeenCalledTimes(2));
    expect(give).toHaveBeenCalledWith("app", "123456");
    expect((save.mock.calls as unknown[][])[1]![0]).toMatchObject({ mode: "optional" });
    await waitFor(() => expect(screen.queryByLabelText("6-digit code")).toBeNull());
  });

  it("says that a code is wrong, and saves nothing", async () => {
    const { save } = show("app", [no("code_wrong")]);
    fireEvent.change(await code(), { target: { value: "000000" } });
    fireEvent.click(confirm());
    expect(await screen.findByText(/That code is not right/)).toBeTruthy();
    expect(save).toHaveBeenCalledTimes(1);
    expect((await code()).value).toBe("");
  });

  it("emails a code to who has no app, and another one when asked", async () => {
    const { start } = show("email");
    await code();
    expect(screen.getByText(/We emailed you a code/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Email me another code" }));
    await waitFor(() => expect(start).toHaveBeenCalledTimes(2));
  });

  it("takes an email code in place of the app when the phone is lost", async () => {
    const { save, start, give } = show("app", [ok], true);
    await code();
    fireEvent.click(screen.getByRole("button", { name: "Email me a code instead" }));
    expect(await screen.findByText(/We emailed you a code/)).toBeTruthy();
    expect(start).toHaveBeenLastCalledWith("email");
    fireEvent.change(await code(), { target: { value: "654321" } });
    fireEvent.click(confirm());
    await waitFor(() => expect(give).toHaveBeenCalledWith("email", "654321"));
    await waitFor(() => expect(save).toHaveBeenCalledTimes(2));
  });

  it("says what to do where no email code can stand in", async () => {
    show("app");
    await code();
    expect(screen.queryByRole("button", { name: "Email me a code instead" })).toBeNull();
    expect(screen.getByText(/No longer have it/)).toBeTruthy();
  });

  it("saves nothing when the person cancels", async () => {
    const { save } = show("app");
    await code();
    fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
    await waitFor(() => expect(screen.queryByLabelText("6-digit code")).toBeNull());
    expect(save).toHaveBeenCalledTimes(1);
  });
});

const mine: TwoFactorState = {
  mode: "mandatory",
  applies: true,
  role_methods: ["app", "email"],
  methods: ["app", "email"],
  user_on: false,
  locked: false,
  remember_days: 0,
  self_off: false,
  may_turn_on: false,
  may_turn_off: false,
  has_app: true,
  is_super_admin: true,
  backup_codes: true,
  backup_codes_left: 3,
  blocked: false,
  starts_at: null,
};

describe("a Super Admin changes their own second step", () => {
  function profile(first: string) {
    const start = vi
      .fn()
      .mockResolvedValueOnce(no(first))
      .mockResolvedValue({
        ok: true,
        data: { sealed: "s", key: "ABCD EFGH", qr: { size: 21, d: "M0 0" } },
      });
    const makeCodes = vi
      .fn()
      .mockResolvedValueOnce(no(first))
      .mockResolvedValue({ ok: true, data: { codes: ["aaaaa-bbbbb"] } });
    const give = vi.fn(async () => ok);
    render(
      <MyTwoFactor
        state={mine}
        setOn={vi.fn()}
        start={start}
        confirm={vi.fn()}
        makeCodes={makeCodes}
        freshStep={{
          start: vi.fn(async () => ({
            ok: true as const,
            data: { how: "app" as const, orEmail: false },
          })),
          give,
        }}
      />,
    );
    return { start, makeCodes, give };
  }
  async function answer() {
    fireEvent.change(await code(), { target: { value: "123456" } });
    fireEvent.click(confirm());
  }

  it("gives the code of the app there is before a new key is shown", async () => {
    const { start } = profile("fresh_step_needed");
    fireEvent.click(screen.getByRole("button", { name: "Set up authenticator app" }));
    await code();
    expect(screen.queryByText("ABCD EFGH")).toBeNull();
    expect(screen.getByText(/No longer have it/)).toBeTruthy();
    await answer();
    expect(await screen.findByText("ABCD EFGH")).toBeTruthy();
    expect(start).toHaveBeenCalledTimes(2);
  });

  it("gives it again when it ran out while the new key was scanned, and keeps that key", async () => {
    const start = vi.fn(async () => ({
      ok: true as const,
      data: { sealed: "s", key: "ABCD EFGH", qr: { size: 21, d: "M0 0" } },
    }));
    const keep = vi
      .fn<() => Promise<AdminResult<unknown>>>()
      .mockResolvedValueOnce(no("fresh_step_needed"))
      .mockResolvedValue(ok);
    const { container } = render(
      <MyTwoFactor
        state={mine}
        setOn={vi.fn()}
        start={start}
        confirm={keep}
        makeCodes={vi.fn()}
        freshStep={{
          start: vi.fn(async () => ({
            ok: true as const,
            data: { how: "app" as const, orEmail: false },
          })),
          give: vi.fn(async () => ok),
        }}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Set up authenticator app" }));
    await screen.findByText("ABCD EFGH");
    fireEvent.change(container.querySelector("#tf-setup-code")!, { target: { value: "111111" } });
    fireEvent.click(confirm());
    const dialog = within(await screen.findByRole("dialog"));
    fireEvent.change(dialog.getByLabelText("6-digit code"), { target: { value: "123456" } });
    fireEvent.click(dialog.getByRole("button", { name: "Confirm" }));
    await waitFor(() => expect(keep).toHaveBeenCalledTimes(2));
    expect(keep).toHaveBeenLastCalledWith("s", "111111");
    expect(start).toHaveBeenCalledTimes(1);
  });

  it("and before new backup codes", async () => {
    const { makeCodes } = profile("fresh_step_needed");
    fireEvent.click(screen.getByRole("button", { name: "Make new backup codes" }));
    fireEvent.click(screen.getAllByRole("button", { name: "Make new backup codes" }).at(-1)!);
    await answer();
    expect(await screen.findByText("aaaaa-bbbbb")).toBeTruthy();
    expect(makeCodes).toHaveBeenCalledTimes(2);
  });

  it("and before a Super Admin turns their own off", async () => {
    const setOn = vi
      .fn<(on: boolean) => Promise<AdminResult<unknown>>>()
      .mockResolvedValueOnce(no("fresh_step_needed"))
      .mockResolvedValue(ok);
    render(
      <MyTwoFactor
        state={{ ...mine, mode: "optional", user_on: true, may_turn_off: true }}
        setOn={setOn}
        start={vi.fn()}
        confirm={vi.fn()}
        makeCodes={vi.fn()}
        freshStep={{
          start: vi.fn(async () => ({
            ok: true as const,
            data: { how: "app" as const, orEmail: false },
          })),
          give: vi.fn(async () => ok),
        }}
      />,
    );
    fireEvent.click(screen.getByRole("switch"));
    await answer();
    await waitFor(() => expect(setOn).toHaveBeenCalledTimes(2));
    expect(setOn).toHaveBeenLastCalledWith(false);
  });

  it("is told when it cannot be done in this session", async () => {
    profile("app_in_use");
    fireEvent.click(screen.getByRole("button", { name: "Set up authenticator app" }));
    expect(await screen.findByText(/Sign out and sign in again first/)).toBeTruthy();
    expect(screen.queryByLabelText("6-digit code")).toBeNull();
  });
});
