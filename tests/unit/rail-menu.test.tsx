import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { RailMenu } from "@/core/shell/RailMenu";
import { initials } from "@/core/shell/AppShell";

const groups = [
  {
    id: "work",
    label: "Daily work",
    items: [{ id: "a", label: "Orders", icon: null, count: 3, alert: true }],
  },
  {
    id: "earnings",
    label: "Earnings and pay",
    items: [{ id: "b", label: "My earnings", icon: null }],
  },
  { id: "reports", label: "Reports", items: [{ id: "c", label: "Dashboard", icon: null }] },
];

describe("compact left menu", () => {
  it("shows the big button, counts, foot rows and the person; folds the quiet groups", () => {
    const onNavigate = vi.fn();
    const create = vi.fn();
    render(
      <RailMenu
        product={{ name: "HomeDesk", mark: null }}
        groups={groups}
        activeId="a"
        onNavigate={onNavigate}
        create={{ label: "New first entry", onClick: create }}
        footer={[{ id: "settings-home", label: "Settings", icon: null }]}
        user={<span>Anjali · Branch manager</span>}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /New first entry/ }));
    expect(create).toHaveBeenCalled();
    expect(screen.getByText("3")).toBeTruthy();
    expect(screen.getByRole("button", { name: /Orders/ }).getAttribute("aria-current")).toBe(
      "page",
    );
    // Earnings and Reports start folded; Daily work is open.
    expect(screen.queryByRole("button", { name: "My earnings" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /Earnings and pay/ }));
    fireEvent.click(screen.getByRole("button", { name: /My earnings/ }));
    expect(onNavigate).toHaveBeenCalledWith("b");
    fireEvent.click(screen.getByRole("button", { name: /Settings/ }));
    expect(onNavigate).toHaveBeenCalledWith("settings-home");
    expect(screen.getByText(/Anjali/)).toBeTruthy();
  });

  it("never folds the group that holds the open page", () => {
    render(
      <RailMenu
        product={{ name: "HomeDesk", mark: null }}
        groups={groups}
        activeId="c"
        onNavigate={() => {}}
        footer={[]}
      />,
    );
    expect(screen.getByRole("button", { name: /Dashboard/ })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /New first entry/ })).toBeNull();
  });

  it("makes initials for the badge", () => {
    expect(initials("Anjali Rajan")).toBe("AR");
    expect(initials("Tony")).toBe("TO");
    expect(initials("  ")).toBe("");
  });
});
