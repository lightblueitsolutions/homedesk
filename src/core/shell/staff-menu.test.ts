import { describe, expect, it } from "vitest";
import { render } from "@testing-library/react";
import { railIcon } from "./rail-icons";
import { staffMenu } from "./staff-menu";

const idsOf = (menu: ReturnType<typeof staffMenu>) =>
  menu.groups.flatMap((g) => g.items.map((i) => i.id));

describe("the left menu of one person, built on the server (DL-6240)", () => {
  it("holds only what the person may open", () => {
    const all = idsOf(staffMenu());
    const none = staffMenu({ access: [] });
    expect(all.length).toBeGreaterThan(idsOf(none).length);
    expect(none.create).toBeNull();
    for (const id of idsOf(none)) expect(all).toContain(id);
  });

  it("offers a new first entry to whoever may make one, as the button and not as a row", () => {
    const menu = staffMenu({ access: ["jobs.create_first_entry"] });
    expect(menu.create).toBe("/jobs/new");
    expect(idsOf(menu)).not.toContain("jobs-new");
  });

  it("gives every row its name and a picture that exists", () => {
    for (const g of staffMenu().groups) {
      expect(g.items.length).toBeGreaterThan(0);
      for (const i of g.items) {
        expect(i.label).not.toMatch(/^[a-z]+(\.\w+)+$/i);
        const { container, unmount } = render(railIcon(i.icon));
        expect(container.querySelector("svg > *"), i.id).not.toBeNull();
        unmount();
      }
    }
  });

  it("fills in the company's own words", () => {
    const words = JSON.stringify(staffMenu({ labelVars: { plural: "Clients" } }));
    expect(words).toContain("Clients");
    expect(words).not.toContain("{plural}");
  });
});
