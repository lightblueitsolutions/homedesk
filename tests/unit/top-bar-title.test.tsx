import { afterEach, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { render, screen } from "@testing-library/react";
import { renderToString } from "react-dom/server";
import { liftPageHeader } from "@/core/ui/LiftedPageHeader";
import { RailMenu } from "@/core/shell/RailMenu";
import { mayLiftPageActions } from "@/core/shell/page-actions";
import type { PageHeaderProps } from "@/core/ui/ds/types";

// Ibrahim, 4 Dec 2026: match the approved prototype fully, with the menu staying on the left.
// The page title shows in the top bar and the search sits in the left menu (DL-2011).

function FakeHeader({ title, meta, actions }: PageHeaderProps) {
  return (
    <header className="hd-page-head">
      <h1 className="hd-page-head__title">{title}</h1>
      {meta ? <div className="hd-page-head__meta">{meta}</div> : null}
      <div className="hd-page-head__actions">{actions}</div>
    </header>
  );
}
const PageHeader = liftPageHeader(FakeHeader);

describe("page title in the top bar", () => {
  it("takes its final room before the page is running, so nothing below it moves (DL-5505)", () => {
    const html = (el: React.ReactElement) => renderToString(el);
    expect(html(<PageHeader title="Money" />)).toContain('data-lift-wait="title"');
    const button = <button>Refresh</button>;
    expect(html(<PageHeader title="Jobs" actions={button} />)).toContain(
      'data-lift-wait="actions"',
    );
    // Buttons that stay in the page keep their row from the start.
    expect(html(<PageHeader title="Anita" actions={button} liftActions={false} />)).toContain(
      'data-lift-wait="title"',
    );
    render(<PageHeader title="Running" />);
    expect(document.querySelector(".hd-page-head-host")?.getAttribute("data-lift-wait")).toBeNull();
  });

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

  it("a status line with a link keeps working in the page and is left out of the copy", () => {
    render(
      <>
        <div id="app-topbar-title" data-testid="slot" />
        <PageHeader title="Anita Varghese" meta={<a href="tel:+919811100001">98111 00001</a>} />
      </>,
    );
    // The page's own link is the one that can be reached; any copy in the top bar is inert.
    const links = Array.from(document.querySelectorAll('a[href^="tel:"]'));
    const live = links.filter((a) => !a.closest("[inert]"));
    expect(live).toHaveLength(1);
    expect(screen.getByTestId("slot").contains(live[0] ?? null)).toBe(false);
    // From 900px the page's status line is clipped only when it holds nothing to press, and the
    // top bar copy drops a status line that does (PR 112 review, B1).
    const density = readFileSync("src/core/ui/look-density.css", "utf8");
    expect(density).toMatch(
      /\.hd-page-head__meta:not\(:has\(a, button, input, select, textarea, \[tabindex\]\)\)/,
    );
    const shell = readFileSync("src/core/shell/shell.css", "utf8");
    expect(shell).toMatch(
      /\.app-topbar__heading-meta:has\(a, button, input, select, textarea, \[tabindex\]\) \{\s*display: none;/,
    );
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

  describe("the page's buttons in the top bar from 1200px (DL-2012)", () => {
    afterEach(() => {
      vi.unstubAllGlobals();
    });
    function setWide(wide: boolean) {
      vi.stubGlobal(
        "matchMedia",
        vi.fn(() => ({
          matches: wide,
          addEventListener: vi.fn(),
          removeEventListener: vi.fn(),
        })),
      );
    }
    function renderPage() {
      render(
        <>
          <div id="app-topbar-title" />
          <div id="app-topbar-actions" data-testid="actions-slot" />
          <main data-testid="page">
            <PageHeader
              title="Pharmacy delivery"
              actions={
                <>
                  <select aria-label="Branch" />
                  <button>Refresh</button>
                </>
              }
            />
          </main>
        </>,
      );
    }

    it("moves the real buttons (once, not a copy) into the top bar on a wide screen", () => {
      setWide(true);
      renderPage();
      const slot = screen.getByTestId("actions-slot");
      const refresh = screen.getByRole("button", { name: "Refresh" });
      expect(screen.getAllByRole("button", { name: "Refresh" })).toHaveLength(1);
      expect(slot.contains(refresh)).toBe(true);
      expect(slot.contains(screen.getByRole("combobox", { name: "Branch" }))).toBe(true);
      expect(slot.closest("[aria-hidden]")).toBeNull();
      // The page keeps its h1.
      expect(screen.getByRole("heading", { level: 1, name: "Pharmacy delivery" })).toBeTruthy();
    });

    it("keeps the status line in the page while the buttons are up, and lets a page opt out", () => {
      setWide(true);
      render(
        <>
          <div id="app-topbar-title" />
          <div id="app-topbar-actions" data-testid="actions-slot" />
          <PageHeader
            title="Anita Varghese"
            liftActions={false}
            actions={<button>Remove</button>}
          />
        </>,
      );
      // A page that removes data keeps that button in the page (PR 117 review N3).
      expect(screen.getByTestId("actions-slot").childElementCount).toBe(0);
      const host = document.querySelector(".hd-page-head-host");
      expect(host?.getAttribute("data-lifted-actions")).toBeNull();
      // The page's status line is clipped only when the buttons did not move up (review B1).
      const density = readFileSync("src/core/ui/look-density.css", "utf8");
      expect(density).toContain('[data-lifted="true"]:not([data-lifted-actions="true"])');
      const shell = readFileSync("src/core/shell/shell.css", "utf8");
      expect(shell).toMatch(
        /\.app-topbar:has\(\.app-topbar__actions\) \.app-topbar__heading-meta \{\s*display: none;/,
      );
    });

    it("keeps the buttons in the page when the screen is narrower", () => {
      setWide(false);
      renderPage();
      const refresh = screen.getByRole("button", { name: "Refresh" });
      expect(screen.getByTestId("page").contains(refresh)).toBe(true);
      expect(screen.getByTestId("actions-slot").childElementCount).toBe(0);
    });
  });

  it("protected screens keep their buttons in the page (PR 117 review M2)", () => {
    for (const p of [
      "/staff",
      "/staff/roles/abc",
      "/branches/new",
      "/money/pay-later",
      "/earnings/rules",
      "/settings/loyalty",
      "/me",
    ]) {
      expect(mayLiftPageActions(p)).toBe(false);
    }
    for (const p of ["/", "/jobs", "/customers", "/leads", "/complaints", "/settings/sms"]) {
      expect(mayLiftPageActions(p)).toBe(true);
    }
    // A name that only starts the same is not caught.
    expect(mayLiftPageActions("/staff-documents")).toBe(true);
    const shell = readFileSync("src/core/shell/AppShell.tsx", "utf8");
    expect(shell).toMatch(/liftActions \? \(\s*<div\s+id="app-topbar-actions"/);
  });
});
