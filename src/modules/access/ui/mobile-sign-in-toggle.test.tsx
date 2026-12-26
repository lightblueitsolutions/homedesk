// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MobileSignInToggle } from "./SignInExtras";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
afterEach(cleanup);

const toggle = () => screen.getByRole("switch");
const refused = {
  ok: true,
  data: {
    is_mobile_sign_in_on: false,
    must_change: [
      { id: "p1", name: "Demo One", mobile: "+919822200901", why: "used" },
      { id: "p2", name: "Demo Two", mobile: "+919822200902", why: "twice" },
    ],
  },
};

describe("Mobile sign-in switch (DL-5256)", () => {
  it("goes on when every number belongs to one person", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: { is_mobile_sign_in_on: true } });
    render(<MobileSignInToggle initial={false} save={save} />);
    fireEvent.click(toggle());
    await waitFor(() => expect(toggle().getAttribute("aria-checked")).toBe("true"));
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("stays off and lists the people whose number must change, each with a link and the reason", async () => {
    render(<MobileSignInToggle initial={false} save={vi.fn().mockResolvedValue(refused)} />);
    fireEvent.click(toggle());
    expect((await screen.findByRole("alert")).textContent).toContain("Still off");
    expect(toggle().getAttribute("aria-checked")).toBe("false");
    expect(screen.getByRole("link", { name: "Demo One" }).getAttribute("href")).toBe("/staff/p1");
    const rows = screen.getAllByRole("listitem").map((r) => r.textContent);
    expect(rows).toHaveLength(2);
    expect(rows[0]).toContain("+91 98222 00901");
    expect(rows[0]).toContain("Already used for sign-in elsewhere");
    expect(rows[1]).toContain("change one of them");
  });

  it("clears the list once it goes on", async () => {
    const save = vi
      .fn()
      .mockResolvedValueOnce(refused)
      .mockResolvedValueOnce({ ok: true, data: { is_mobile_sign_in_on: true } });
    render(<MobileSignInToggle initial={false} save={save} />);
    fireEvent.click(toggle());
    await screen.findByRole("alert");
    fireEvent.click(toggle());
    await waitFor(() => expect(toggle().getAttribute("aria-checked")).toBe("true"));
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.queryAllByRole("listitem")).toHaveLength(0);
  });

  it.each([
    [
      "is a refusal",
      () => Promise.resolve({ ok: false as const, errors: ["not_allowed" as const] }),
    ],
    ["never comes", () => Promise.reject(new Error("offline"))],
  ])("stays off and says so when the answer %s", async (_case, save) => {
    render(<MobileSignInToggle initial={false} save={save} />);
    fireEvent.click(toggle());
    expect((await screen.findByRole("alert")).textContent).not.toBe("");
    expect(toggle().getAttribute("aria-checked")).toBe("false");
  });
});
