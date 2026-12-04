import { describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { render, screen } from "@testing-library/react";
import { liftPageHeader } from "@/core/ui/LiftedPageHeader";
import { RailMenu } from "@/core/shell/RailMenu";
import type { PageHeaderProps } from "@/core/ui/ds/types";

// Ibrahim, 4 Dec 2026: match the approved prototype fully, with the menu staying on the left.
// The page title shows in the top bar and the search sits in the left menu (DL-2011).

function FakeHeader({ title, actions }: PageHeaderProps) {
  return (
    <header className="hd-page-head">
      <h1 className="hd-page-head__title">{title}</h1>
      <div className="hd-page-head__actions">{actions}</div>
    </header>
  );
}
const PageHeader = liftPageHeader(FakeHeader);

describe("page title in the top bar", () => {
  it("copies the first header's title, section and status into the top bar slot", () => {
    render(
      <>
        <div id="app-topbar-title" data-testid="slot" />
        <PageHeader
          title="Pharmacy delivery"
          breadcrumbs={["Jobs"]}
          meta="1 open"
          actions={<button>Refresh</button>}
        />
        <PageHeader title="A second header" />
      </>,
    );
    const slot = screen.getByTestId("slot");
    expect(slot.textContent).toContain("Pharmacy delivery");
    expect(slot.textContent).toContain("Jobs");
    expect(slot.textContent).toContain("1 open");
    // Only the first header is lifted; the copy is hidden from screen readers.
    expect(slot.textContent).not.toContain("A second header");
    expect(slot.firstElementChild?.getAttribute("aria-hidden")).toBe("true");
    // The page keeps its own h1 and its buttons.
    expect(screen.getByRole("heading", { level: 1, name: "Pharmacy delivery" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Refresh" })).toBeTruthy();
    const hosts = document.querySelectorAll(".hd-page-head-host");
    expect(hosts[0]?.getAttribute("data-lifted")).toBe("true");
    expect(hosts[1]?.getAttribute("data-lifted")).toBeNull();
  });

  it("changes nothing where there is no top bar slot (field, console, public pages)", () => {
    render(<PageHeader title="My day" />);
    expect(document.querySelector(".hd-page-head-host")?.getAttribute("data-lifted")).toBeNull();
    expect(screen.getByRole("heading", { level: 1, name: "My day" })).toBeTruthy();
  });

  it("puts the search box in the left menu, under the brand", () => {
    render(
      <RailMenu
        product={{ name: "HomeDesk", mark: null }}
        groups={[]}
        footer={[]}
        onNavigate={vi.fn()}
        search={<input aria-label="Search" />}
        create={{ label: "New first entry", onClick: vi.fn() }}
      />,
    );
    const nav = screen.getByRole("navigation");
    const search = screen.getByRole("textbox", { name: "Search" });
    expect(nav.contains(search)).toBe(true);
    const create = screen.getByRole("button", { name: "New first entry" });
    // Brand, then search, then the New first entry button.
    expect(search.compareDocumentPosition(create) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it("the office top bar holds the title slot, not the search box", () => {
    const shell = readFileSync("src/core/shell/AppShell.tsx", "utf8");
    const topbar = shell.slice(shell.indexOf('<header className="app-topbar">'));
    expect(topbar).toContain('id="app-topbar-title"');
    expect(topbar.slice(0, topbar.indexOf("</header>"))).not.toContain("app-search");
  });
});
