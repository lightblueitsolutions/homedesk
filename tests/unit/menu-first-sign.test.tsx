import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { startTransition, useSyncExternalStore } from "react";
import { AppShell } from "@/core/shell/AppShell";
import { staffMenu } from "@/core/shell/staff-menu";
import { customerLabelVars } from "@/modules/customers/lib/label";

// A router whose next page takes as long as the test says, as a slow phone line does.
let path = "/";
let arrive: () => void = () => {};
const heard = new Set<() => void>();
const prefetch = vi.fn();
const push = vi.fn((to: string) => {
  // Next.js moves inside a transition that ends when the next page (or its loading screen) is there.
  startTransition(async () => {
    await new Promise<void>((done) => (arrive = done));
    path = to;
    heard.forEach((h) => h());
  });
});
const router = { push, prefetch, refresh: vi.fn() };
vi.mock("next/navigation", () => ({
  useRouter: () => router,
  usePathname: () =>
    useSyncExternalStore(
      (h) => (heard.add(h), () => heard.delete(h)),
      () => path,
    ),
  useSearchParams: () => new URLSearchParams(),
}));

window.matchMedia ??= ((query: string) => ({
  matches: true,
  media: query,
  addEventListener: () => {},
  removeEventListener: () => {},
})) as unknown as typeof window.matchMedia;

beforeEach(() => {
  path = "/";
  prefetch.mockClear();
});
afterEach(cleanup);

const shell = () =>
  render(
    <AppShell
      menu={staffMenu({ labelVars: customerLabelVars({ singular: "Client", plural: "Clients" }) })}
    >
      <p>{"body"}</p>
    </AppShell>,
  );
const row = (name: string) => screen.getByRole("button", { name });
const lit = () => document.querySelector(".rail-menu [data-active]")?.textContent;

describe("the menu answers a click at once (DL-5753)", () => {
  it("lights the row that was clicked while its page is still on the way", async () => {
    shell();
    expect(lit()).toBe("Home");
    await act(async () => void fireEvent.click(row("Settings")));
    expect(lit()).toBe("Settings");
    // The page open now is still the page read out as current.
    expect(row("Home").getAttribute("aria-current")).toBe("page");
    expect(row("Settings").getAttribute("aria-current")).toBeNull();
    await act(async () => arrive());
    expect(lit()).toBe("Settings");
    expect(row("Settings").getAttribute("aria-current")).toBe("page");
  });

  it("falls back to the open page when the move comes to nothing", async () => {
    push.mockImplementationOnce(() => {});
    shell();
    await act(async () => void fireEvent.click(row("Settings")));
    expect(lit()).toBe("Home");
  });

  it("fetches the page's empty frame when the pointer or the keyboard comes to its row", () => {
    shell();
    expect(prefetch).not.toHaveBeenCalled();
    fireEvent.pointerEnter(row("Settings"));
    expect(prefetch.mock.calls).toEqual([["/settings"]]);
    fireEvent.focus(row("Settings"));
    expect(prefetch.mock.calls.every(([to]) => to === "/settings")).toBe(true);
  });
});
