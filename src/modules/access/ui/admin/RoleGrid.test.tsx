// @vitest-environment jsdom
import { describe, expect, it } from "vitest";
import { useState } from "react";
import { fireEvent, render, screen } from "@testing-library/react";
import { RoleGrid } from "./RoleGrid";

function Harness({ start = {} as Record<string, string>, readOnly = false }) {
  const [rights, setRights] = useState<Record<string, string>>(start);
  return (
    <>
      <output data-testid="rights">{JSON.stringify(rights)}</output>
      <RoleGrid
        rights={rights}
        onChange={setRights}
        readOnly={readOnly}
        keyAddedAt={{ "insights.report_points": "2026-12-11T12:00:00Z" }}
        savedAt="2026-12-01T00:00:00Z"
      />
    </>
  );
}
const rights = () => JSON.parse(screen.getByTestId("rights").textContent ?? "{}");

describe("RoleGrid (standard 6.3)", () => {
  it("renders switches only, never a checkbox", () => {
    const { container } = render(<Harness />);
    expect(container.querySelectorAll('input[type="checkbox"], [role="checkbox"]')).toHaveLength(0);
    expect(screen.getAllByRole("switch").length).toBeGreaterThan(40);
  });

  it("Auto-View and the half-on Full access", () => {
    render(<Harness />);
    fireEvent.click(screen.getByRole("switch", { name: "Customer records: Edit customers" }));
    expect(rights()).toEqual({ "customers.edit": "full", "customers.view": "full" });
    const full = screen.getByRole("switch", { name: "Full access: Customer records, Some" });
    expect(full.getAttribute("data-state")).toBe("mixed");
    fireEvent.click(full);
    expect(full.getAttribute("data-state")).toBe("on");
    expect(full.getAttribute("aria-label")).toBe("Full access: Customer records");
    fireEvent.click(screen.getByRole("switch", { name: "Customer records: View customers" }));
    expect(rights()).toEqual({});
  });

  it("More permissions opens sub-permissions and limits; a limit needs its right", () => {
    render(<Harness />);
    fireEvent.click(screen.getByRole("button", { name: "More permissions for Jobs" }));
    const limit = screen.getByRole("switch", { name: "Moves stages only on jobs given to them" });
    expect((limit as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getByRole("switch", { name: "Jobs: Move job stages" }));
    fireEvent.click(
      screen.getByRole("switch", { name: "Moves stages only on jobs given to them" }),
    );
    expect(rights()).toEqual({ "jobs.move_stage": "own" });
  });

  it("shows New on a report added after the role was saved", () => {
    render(<Harness />);
    expect(screen.getAllByText("New").length).toBeGreaterThan(0);
  });

  it("a role with only View reports shows every report it opens as on and locked", () => {
    render(<Harness start={{ "insights.view_reports": "full" }} />);
    const view = screen.getByRole("switch", { name: "Points report: View" });
    expect(view.getAttribute("aria-checked")).toBe("true");
    expect((view as HTMLButtonElement).disabled).toBe(true);
    const dl = screen.getByRole("switch", { name: "Points report: Export" });
    expect(dl.getAttribute("aria-checked")).toBe("false");
    expect((dl as HTMLButtonElement).disabled).toBe(false);
    expect(
      screen.getByRole("switch", { name: "View all reports" }).getAttribute("aria-checked"),
    ).toBe("true");
    expect(screen.getByRole("switch", { name: "Full access to all reports, Some" })).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: "View all reports" }));
    expect(rights()).toEqual({});
  });

  it("view-only roles cannot be changed", () => {
    render(<Harness readOnly start={{ "customers.view": "full" }} />);
    const sw = screen.getByRole("switch", { name: "Customer records: View customers" });
    expect((sw as HTMLButtonElement).disabled).toBe(true);
  });
});
