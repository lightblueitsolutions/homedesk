import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import { TwoFactorBanner } from "./TwoFactorBanner";

// Standard 8.1 §5.7 (DL-5943): the line on every page during the grace period.
describe("TwoFactorBanner", () => {
  it("shows nothing to a person who owes nothing", () => {
    const { container } = render(<TwoFactorBanner notice={null} when="" />);
    expect(container.textContent).toBe("");
  });
  it("says until when, and leads to where it is set up", () => {
    render(
      <TwoFactorBanner
        notice={{ startsAt: "2027-01-03T10:00:00Z", setUp: true }}
        when="3 Jan 2027, 3:30 PM"
      />,
    );
    expect(screen.getByRole("status").textContent).toContain("Set it up by 3 Jan 2027, 3:30 PM.");
    expect(screen.getByRole("link", { name: "Set up now" }).getAttribute("href")).toBe(
      "/me#two-step",
    );
  });
  it("tells a person with email codes only what will be asked, with nothing to set up", () => {
    render(
      <TwoFactorBanner
        notice={{ startsAt: "2027-01-03T10:00:00Z", setUp: false }}
        when="3 Jan 2027, 3:30 PM"
      />,
    );
    expect(screen.getByRole("status").textContent).toContain("From 3 Jan 2027, 3:30 PM");
    expect(screen.queryByRole("link")).toBeNull();
  });
});
