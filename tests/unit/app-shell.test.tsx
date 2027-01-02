import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { AppShell, searchHref } from "@/core/shell/AppShell";
import { staffMenu } from "@/core/shell/staff-menu";
import { customerLabelVars } from "@/modules/customers/lib/label";

const push = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh: vi.fn() }),
  usePathname: () => "/",
  useSearchParams: () => new URLSearchParams(),
}));

// jsdom has no matchMedia; the clock asks whether the screen is desktop width.
window.matchMedia ??= ((query: string) => ({
  matches: true,
  media: query,
  onchange: null,
  addEventListener: () => {},
  removeEventListener: () => {},
  addListener: () => {},
  removeListener: () => {},
  dispatchEvent: () => false,
})) as typeof window.matchMedia;

describe("app shell", () => {
  it("names the customers menu with the tenant's own word", () => {
    render(
      <AppShell
        menu={staffMenu({
          labelVars: customerLabelVars({ singular: "Patient", plural: "Patients" }),
        })}
      >
        <p>body</p>
      </AppShell>,
    );
    expect(screen.getAllByText("Patients").length).toBeGreaterThan(0);
    expect(screen.queryByText("{plural}")).toBeNull();
  });

  it("sends the top bar search to the search page", () => {
    push.mockClear();
    render(
      <AppShell
        menu={staffMenu({
          labelVars: customerLabelVars({ singular: "Customer", plural: "Customers" }),
        })}
      >
        <p>body</p>
      </AppShell>,
    );
    const box = screen.getByRole("searchbox", { name: "Search HomeDesk" });
    fireEvent.change(box, { target: { value: "  98111 & co " } });
    fireEvent.submit(box);
    expect(push).toHaveBeenCalledWith("/search?q=98111%20%26%20co");
  });

  it("ignores an empty search", () => {
    expect(searchHref("   ")).toBeNull();
    expect(searchHref("x".repeat(150))).toBe(`/search?q=${"x".repeat(100)}`);
  });
});
