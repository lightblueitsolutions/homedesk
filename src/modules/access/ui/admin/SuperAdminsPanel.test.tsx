import { render, screen, within } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { SuperAdminsPanel } from "./SuperAdminsPanel";

describe("the Super Admins on the company profile (standard 2.3, DL-5866)", () => {
  it("shows the name, email and phone of each, and nothing to type or press", () => {
    render(
      <SuperAdminsPanel
        people={[
          { id: "1", name: "Asha Demo", email: "asha@demo.test", phone: "+919800000101" },
          { id: "2", name: "Ravi Demo", email: null, phone: "+919800000102" },
        ]}
      />,
    );
    const rows = within(screen.getByRole("list", { name: "Super Admins" })).getAllByRole(
      "listitem",
    );
    expect(rows).toHaveLength(2);
    expect(rows[0]?.textContent).toContain("Asha Demo");
    expect(rows[0]?.textContent).toContain("asha@demo.test");
    expect(rows[0]?.textContent).toContain("+91 98000 00101");
    expect(rows[1]?.textContent).toContain("Not given");
    for (const role of ["button", "textbox", "link"]) expect(screen.queryByRole(role)).toBeNull();
  });
  it("is left out for a person who may not see the staff", () => {
    const { container } = render(<SuperAdminsPanel people={[]} />);
    expect(container.innerHTML).toBe("");
  });
});
