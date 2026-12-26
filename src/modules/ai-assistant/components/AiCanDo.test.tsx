import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { AiCanDo, CAN } from "./AiCanDo";

vi.mock("server-only", () => ({}));
const { TOOLS } = await import("../server/tools");

describe("what the AI assistant can do", () => {
  it("shows an example for everything it can do today, and nothing it cannot", () => {
    // A new tool needs its line here; "who am I" and the lists of names are only steps on the way.
    const steps = ["whoami", "list_workspaces"];
    expect(Object.keys(CAN).sort()).toEqual(
      TOOLS.map((x) => x.name)
        .filter((n) => !steps.includes(n))
        .sort(),
    );
  });

  it("says plainly what stays on the HomeDesk screens", () => {
    render(<AiCanDo />);
    expect(screen.getAllByRole("listitem")).toHaveLength(Object.keys(CAN).length);
    expect(screen.getByText(/Which orders in Deliveries are late/)).toBeTruthy();
    expect(screen.getByText(/cannot take an order, move a stage, record money/)).toBeTruthy();
  });
});
