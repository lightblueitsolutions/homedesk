import { describe, expect, it } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { useState } from "react";
import { RoleGrid } from "./RoleGrid";
import type { Grants } from "../../role-grid";

function Harness({ start, readOnly = false }: { start: Grants; readOnly?: boolean }) {
  const [g, setG] = useState<Grants>(start);
  return (
    <>
      <RoleGrid grants={g} onChange={setG} readOnly={readOnly} savedAt="2026-12-01T00:00:00Z" />
      <output data-testid="grants">{JSON.stringify(g)}</output>
    </>
  );
}

describe("RoleGrid", () => {
  it("has no tick boxes: no inputs at all, only switches", () => {
    const { container } = render(<Harness start={{}} />);
    expect(container.querySelectorAll("input").length).toBe(0);
    expect(container.querySelectorAll('[role="switch"]').length).toBeGreaterThan(50);
  });

  it("a partly-on row's Full access says Some to screen readers", () => {
    render(<Harness start={{ "jobs.view_queue": "full" }} />);
    expect(screen.getByRole("switch", { name: "Full access: Jobs, Some" })).toBeTruthy();
  });

  it("tapping a cell turns View on too (Auto-View)", () => {
    render(<Harness start={{}} />);
    fireEvent.click(screen.getByRole("switch", { name: "Dispatch: Jobs: Dispatch jobs" }));
    const g = JSON.parse(screen.getByTestId("grants").textContent!);
    expect(g).toEqual({ "jobs.dispatch": "full", "jobs.view_queue": "full" });
  });

  it("the Branch Manager's View reports shows on report View cells, locked by the master", () => {
    render(<Harness start={{ "insights.view_reports": "full" }} />);
    const cell = screen.getByRole("switch", {
      name: "View: Points (Given by Full access to all reports)",
    });
    expect(cell.getAttribute("aria-checked")).toBe("true");
    expect((cell as HTMLButtonElement).disabled).toBe(true);
  });

  it("reports added after the role was saved carry a New badge", () => {
    render(<Harness start={{}} />);
    expect(screen.getAllByText("New").length).toBeGreaterThan(0);
  });

  it("view mode changes nothing and shows no New badges", () => {
    render(<Harness start={{}} readOnly />);
    expect(screen.queryAllByText("New").length).toBe(0);
    const sw = screen.getByRole("switch", { name: "Full access: Jobs" }) as HTMLButtonElement;
    expect(sw.disabled).toBe(true);
  });
});

describe("RoleGrid Settings rows (standard 6.1 §8.6)", () => {
  it("Create/Edit on a screen also turns its View on (Auto-View)", () => {
    render(<Harness start={{}} />);
    fireEvent.click(screen.getByRole("switch", { name: "Create / Edit: Stages" }));
    const g = JSON.parse(screen.getByTestId("grants").textContent!);
    expect(g).toEqual({ "settings.stages.manage": "full", "settings.stages.view": "full" });
  });

  it("a screen given by Company settings shows on and locked", () => {
    render(<Harness start={{ "access.manage_settings": "full" }} />);
    const cell = screen.getByRole("switch", { name: /^View: Stages \(Given by/ });
    expect(cell.getAttribute("aria-checked")).toBe("true");
    expect(cell.hasAttribute("disabled")).toBe(true);
  });

  it("a screen only the Owner can change says so and cannot be switched", () => {
    render(<Harness start={{}} />);
    const cell = screen.getByRole("switch", {
      name: /^View: Organisation Profile \(Super Admin only\)/,
    });
    expect(cell.hasAttribute("disabled")).toBe(true);
  });
});
