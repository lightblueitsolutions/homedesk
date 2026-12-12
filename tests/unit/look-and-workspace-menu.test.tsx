import { describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { fireEvent, render, screen } from "@testing-library/react";
import { RailMenu } from "@/core/shell/RailMenu";
import { activeWorkspaceRow, workspaceRowId } from "@/core/shell/AppShell";
import { thumbBox } from "@/core/ui/MotionLayer";

// Ibrahim, 3 Dec 2026: each workspace home is its own row under Workspace home in the left menu,
// not a tab on the workspace home (DL-2001).
const groups = [
  {
    id: "work",
    label: "Daily work",
    items: [
      {
        id: "jobs-home",
        label: "Workspace home",
        icon: null,
        count: 4,
        alert: true,
        children: [
          { id: workspaceRowId("w1"), label: "Lab collection", icon: null, count: 3, alert: true },
          { id: workspaceRowId("w2"), label: "Pharmacy delivery", icon: null },
          { id: workspaceRowId("w3"), label: "Home care", icon: null, count: 1, alert: true },
        ],
      },
      { id: "today", label: "Today sheet", icon: null },
    ],
  },
];

describe("workspaces in the left menu", () => {
  it("shows every workspace as its own row; the parent only opens and folds them", () => {
    const onNavigate = vi.fn();
    render(
      <RailMenu
        product={{ name: "HomeDesk", mark: null }}
        groups={groups}
        activeId={workspaceRowId("w2")}
        onNavigate={onNavigate}
        footer={[]}
      />,
    );
    const pharmacy = screen.getByRole("button", { name: /Pharmacy delivery/ });
    expect(pharmacy.getAttribute("aria-current")).toBe("page");
    fireEvent.click(screen.getByRole("button", { name: /Home care/ }));
    expect(onNavigate).toHaveBeenCalledWith(workspaceRowId("w3"));

    const parent = screen.getByRole("button", { name: /Workspace home/ });
    expect(parent.getAttribute("aria-expanded")).toBe("true");
    expect(parent.getAttribute("data-holds-active")).toBe("true");
    fireEvent.click(parent);
    expect(onNavigate).not.toHaveBeenCalledWith("jobs-home");
    expect(parent.getAttribute("aria-expanded")).toBe("false");
    expect(screen.queryByRole("button", { name: /Lab collection/ })).toBeNull();
    fireEvent.click(parent);
    expect(screen.getByRole("button", { name: /Lab collection/ })).toBeTruthy();
  });

  it("keeps a single workspace as one plain row that opens the workspace home", () => {
    const onNavigate = vi.fn();
    const one = [
      {
        ...groups[0]!,
        items: [{ ...groups[0]!.items[0]!, children: [groups[0]!.items[0]!.children![0]!] }],
      },
    ];
    render(
      <RailMenu
        product={{ name: "HomeDesk", mark: null }}
        groups={one}
        onNavigate={onNavigate}
        footer={[]}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /Workspace home/ }));
    expect(onNavigate).toHaveBeenCalledWith("jobs-home");
    expect(screen.queryByRole("button", { name: /Lab collection/ })).toBeNull();
  });

  it("lights the workspace in the address, or the first one, only on the workspace home", () => {
    const ids = ["w1", "w2", "w3"];
    expect(activeWorkspaceRow("/jobs", "w2", ids)).toBe(workspaceRowId("w2"));
    expect(activeWorkspaceRow("/jobs", null, ids)).toBe(workspaceRowId("w1"));
    expect(activeWorkspaceRow("/jobs", "someone-elses", ids)).toBe(workspaceRowId("w1"));
    expect(activeWorkspaceRow("/jobs/new", "w2", ids)).toBeUndefined();
    expect(activeWorkspaceRow("/jobs", "w1", ["w1"])).toBeUndefined();
  });

  it("no longer draws workspace tabs on the workspace home", () => {
    const src = readFileSync("src/modules/jobs/components/WorkspaceHome.tsx", "utf8");
    expect(src).not.toMatch(/<Tabs\b/);
  });
});

describe("the approved look", () => {
  it("places the sliding tab thumb over the open tab", () => {
    expect(
      thumbBox({ left: 100, top: 50 }, { left: 140.4, top: 54, width: 80.2, height: 28 }),
    ).toEqual({ x: 39, y: 3, w: 80, h: 28 });
  });

  it("loads last, uses the logo blend, and stands still for reduced motion", () => {
    const layout = readFileSync("src/app/layout.tsx", "utf8");
    const imports = [...layout.matchAll(/^import "([^"]+\.css)";/gm)].map((m) => m[1]);
    // The look, then its measurements layer (DL-2008), then the touch and phone-sheet layer
    // (standard 6.1 section 9.7, DL-3450) are the last three stylesheets.
    expect(imports.slice(-3)).toEqual([
      "@/core/ui/look.css",
      "@/core/ui/look-density.css",
      "@/core/ui/touch-and-sheets.css",
    ]);
    const density = readFileSync("src/core/ui/look-density.css", "utf8");
    // Field phone screens keep their large tap targets: every density rule stays in the office frame.
    for (const rule of density.replace(/\/\*[\s\S]*?\*\//g, "").match(/[^{}]+(?=\{)/g) ?? []) {
      if (rule.trim().startsWith("@media")) continue;
      expect(rule).toMatch(/\.app-content|\.app-topbar/);
    }
    const css = readFileSync("src/core/ui/look.css", "utf8");
    expect(css).toMatch(/--grad-logo:\s*linear-gradient\(135deg, #34c896 0%, #69d883 50%, #9ee870/);
    expect(css).toMatch(/@media \(prefers-reduced-motion: reduce\)/);
    // Text on the logo green is dark (Ibrahim, 3 Dec).
    expect(css).toMatch(/\.hd-btn--primary \{[^}]*color: var\(--on-brand\)/);
  });
});
