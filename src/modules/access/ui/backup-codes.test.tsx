import { describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MyTwoFactor, type TwoFactorState } from "./TwoFactorPanels";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const state: TwoFactorState = {
  mode: "mandatory",
  applies: true,
  role_methods: ["app"],
  methods: ["app"],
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
const CODES = Array.from({ length: 10 }, (_, n) => `aaaa${n}-bbbbb`);

async function makeThem() {
  render(
    <MyTwoFactor
      state={state}
      setOn={vi.fn()}
      start={vi.fn()}
      confirm={vi.fn()}
      makeCodes={() => Promise.resolve({ ok: true as const, data: { codes: CODES } })}
      freshStep={{ start: vi.fn(), give: vi.fn() }}
    />,
  );
  fireEvent.click(screen.getByRole("button", { name: "Make new backup codes" }));
  fireEvent.click(screen.getAllByRole("button", { name: "Make new backup codes" }).at(-1)!);
  await screen.findByText(CODES[0]!);
}
const finish = () => screen.getByRole("button", { name: "Finish" }) as HTMLButtonElement;

// Standard 8.1 §5.7 (DL-5869).
describe("new backup codes", () => {
  it("stay on the screen until the person says that they saved them", async () => {
    await makeThem();
    expect(finish().disabled).toBe(true);
    // No second set while this one is not put away: the first would stop working unseen.
    expect(screen.queryByRole("button", { name: "Make new backup codes" })).toBeNull();
    fireEvent.click(screen.getByRole("switch", { name: "I have saved these codes" }));
    expect(finish().disabled).toBe(false);
    fireEvent.click(finish());
    expect(screen.queryByText(CODES[0]!)).toBeNull();
    expect(screen.getByRole("button", { name: "Make new backup codes" })).toBeTruthy();
    cleanup();
  });

  it("can be copied, all ten at once", async () => {
    const writeText = vi.fn(() => Promise.resolve());
    Object.assign(navigator, { clipboard: { writeText } });
    await makeThem();
    fireEvent.click(screen.getByRole("button", { name: "Copy backup codes" }));
    await waitFor(() => expect(writeText).toHaveBeenCalledWith(CODES.join("\n")));
    cleanup();
  });

  it("can be downloaded as a text file", async () => {
    const made: Blob[] = [];
    const names: string[] = [];
    Object.assign(URL, {
      createObjectURL: (b: Blob) => (made.push(b), "blob:codes"),
      revokeObjectURL: () => {},
    });
    const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(function (
      this: HTMLAnchorElement,
    ) {
      names.push(this.download);
    });
    await makeThem();
    fireEvent.click(screen.getByRole("button", { name: "Download" }));
    expect(names).toEqual(["homedesk-backup-codes.txt"]);
    expect(made).toHaveLength(1);
    expect(made[0]!.size).toBe(new Blob([`${CODES.join("\n")}\n`]).size);
    click.mockRestore();
    cleanup();
  });

  it("asks before the page is closed with codes that are not saved yet", async () => {
    await makeThem();
    await waitFor(() => {
      const before = new Event("beforeunload", { cancelable: true });
      window.dispatchEvent(before);
      expect(before.defaultPrevented).toBe(true);
    });
    fireEvent.click(screen.getByRole("switch", { name: "I have saved these codes" }));
    fireEvent.click(finish());
    const after = new Event("beforeunload", { cancelable: true });
    window.dispatchEvent(after);
    expect(after.defaultPrevented).toBe(false);
    cleanup();
  });
});
