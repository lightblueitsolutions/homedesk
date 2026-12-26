import { describe, expect, it } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { useState } from "react";
import { LocationLimits, type Exclusion } from "./LocationLimits";
import { areaOf } from "@/core/permissions/catalogue";

const branches = [
  { id: "b1", name: "Clinic" },
  { id: "b2", name: "Lab centre" },
];

function Harness({ start = [] as Exclusion[] }) {
  const [v, setV] = useState<Exclusion[]>(start);
  return (
    <>
      <LocationLimits branches={branches} areas={["jobs", "money"]} value={v} onChange={setV} />
      <output data-testid="v">{JSON.stringify(v)}</output>
    </>
  );
}

describe("LocationLimits (standard 6.4)", () => {
  it("shows every area on at every location by default, as switches only", () => {
    const { container } = render(<Harness />);
    expect(container.querySelectorAll("input").length).toBe(0);
    const switches = screen.getAllByRole("switch");
    expect(switches).toHaveLength(4);
    expect(switches.every((s) => s.getAttribute("aria-checked") === "true")).toBe(true);
  });

  it("switching an area off at one location removes it there only", () => {
    render(<Harness />);
    fireEvent.click(screen.getAllByRole("switch", { name: /Money and cash/ })[1]!);
    expect(JSON.parse(screen.getByTestId("v").textContent!)).toEqual([
      { branchId: "b2", area: "money" },
    ]);
    expect(screen.getByText("1 off")).toBeTruthy();
  });

  it("switching it back on clears it", () => {
    render(<Harness start={[{ branchId: "b1", area: "jobs" }]} />);
    fireEvent.click(screen.getAllByRole("switch", { name: /Jobs and the queue/ })[0]!);
    expect(JSON.parse(screen.getByTestId("v").textContent!)).toEqual([]);
  });

  it("one front desk: the orders of the other locations can be closed to a person (DL-5923)", () => {
    function Hub() {
      const [v, setV] = useState<Exclusion[]>([]);
      return (
        <>
          <LocationLimits
            branches={[branches[0]!]}
            ordersOnly={[{ id: "b9", name: "East office" }]}
            areas={["jobs", "money"]}
            value={v}
            onChange={setV}
          />
          <output data-testid="v">{JSON.stringify(v)}</output>
        </>
      );
    }
    render(<Hub />);
    expect(screen.getAllByRole("switch")).toHaveLength(3);
    fireEvent.click(screen.getByRole("switch", { name: /East office/ }));
    expect(JSON.parse(screen.getByTestId("v").textContent!)).toEqual([
      { branchId: "b9", area: "jobs" },
    ]);
    fireEvent.click(screen.getByRole("switch", { name: /East office/ }));
    expect(JSON.parse(screen.getByTestId("v").textContent!)).toEqual([]);
  });

  it("company-wide keys have no area and can never be switched off by location", () => {
    expect(areaOf("access.manage_staff")).toBeNull();
    expect(areaOf("customers.view")).toBeNull();
    expect(areaOf("jobs.view_queue")).toBe("jobs");
    expect(areaOf("reports.points.view")).toBe("insights");
  });
});
