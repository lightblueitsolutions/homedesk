import { render, screen, within } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { LegalLinks } from "./LegalLinks";
import { LegalPage } from "./LegalPage";

describe("privacy notice and terms", () => {
  for (const page of ["privacy", "terms"] as const) {
    it(`the ${page} page says it is a draft with a lawyer, above the text`, () => {
      const { container } = render(<LegalPage page={page} />);
      const note = screen.getByRole("note");
      expect(within(note).getByText("Draft, being checked by a lawyer")).toBeTruthy();
      const first = container.querySelector("section")!;
      expect(note.compareDocumentPosition(first) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
      expect(screen.getByText("Built by LIGHT BLUE IT SOLUTIONS")).toBeTruthy();
      // Every key has its text, nothing left to fill in, and no industry is named.
      expect(container.textContent).not.toMatch(/legal\.|\[|\{|lorem/i);
      expect(container.textContent).not.toMatch(
        /patient|medic|clinic|hospital|prescription|health/i,
      );
    });
  }
  it("customers are led to the privacy notice only, beside the page they are filling in", () => {
    render(<LegalLinks forCustomer />);
    expect(screen.queryByRole("link", { name: "Terms" })).toBeNull();
    const link = screen.getByRole("link", { name: "Privacy" });
    expect(link.getAttribute("href")).toBe("/privacy");
    expect(link.getAttribute("target")).toBe("_blank");
  });
});
