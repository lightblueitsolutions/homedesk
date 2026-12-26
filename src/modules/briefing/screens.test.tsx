import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import type { ReactNode } from "react";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";

vi.mock("next/link", () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a href={href} {...rest}>
      {children}
    </a>
  ),
}));

import { BriefingCard } from "./components/BriefingCard";
import { BriefingScreen } from "./components/BriefingScreen";
import { BriefingSettings } from "./components/BriefingSettings";
import type { Briefing } from "./model";

const formats = bindFormats(FALLBACK_REGIONAL);
const briefing: Briefing = {
  day: "2026-03-02",
  today: "2026-03-02",
  is_on: true,
  at: "08:00",
  not_closed: [
    { branch_id: "p2", branch_name: "South", can_close: true, days: ["2026-02-27", "2026-03-01"] },
  ],
  branches: [
    {
      id: "p1",
      name: "North",
      completed: 4,
      late: 1,
      cancelled: 0,
      planned: 6,
      billed: 120000,
      received: 900,
      held: 300,
      driver_held: 50,
      complaints: 2,
      holders: [
        { kind: "staff", name: "Demo Field One", amount: 300 },
        { kind: "driver", name: null, amount: 50 },
      ],
    },
    { id: "p2", name: "South", completed: 0, late: 0, cancelled: 0, planned: 1 },
  ],
  follow_ups: 3,
};

describe("the briefing page", () => {
  it("puts the days not closed before everything else", () => {
    render(<BriefingScreen briefing={briefing} formats={formats} />);
    expect(screen.getAllByRole("heading", { level: 3 })[0]?.textContent).toBe("Days not closed");
    expect(screen.getByRole("link", { name: "27 Feb 2026" }).getAttribute("href")).toBe(
      "/money/close?branch=p2&day=2026-02-27",
    );
  });

  it("opens the list behind a number, and says who holds the cash", () => {
    render(<BriefingScreen briefing={briefing} formats={formats} />);
    expect(screen.getByRole("link", { name: /Orders late\s*1/ }).getAttribute("href")).toContain(
      "/reports/jobs_late?from=2026-03-01&to=2026-03-01",
    );
    expect(screen.getByRole("link", { name: /Follow-ups due\s*3/ })).toBeTruthy();
    const holders = within(screen.getByRole("list", { name: "Who holds the cash" }));
    expect(holders.getByText("Demo Field One")).toBeTruthy();
    expect(holders.getByText(/A colleague you may not see/)).toBeTruthy();
    expect(screen.getByText("No order was finished, late or cancelled.")).toBeTruthy();
  });

  it("never shows more complaints than their list does", () => {
    const branches = [
      { id: "p1", name: "North", complaints: 206 },
      { id: "p2", name: "South", complaints: 200 },
    ];
    render(<BriefingScreen briefing={{ ...briefing, branches }} formats={formats} />);
    expect(screen.getByRole("link", { name: /Open complaints\s*200\+$/ })).toBeTruthy();
    expect(screen.getByRole("link", { name: /Open complaints\s*200$/ })).toBeTruthy();
  });

  it("does not call an older day yesterday", () => {
    render(<BriefingScreen briefing={{ ...briefing, today: "2026-03-05" }} formats={formats} />);
    expect(screen.queryByText(/Yesterday|Today,/)).toBeNull();
    expect(screen.getByRole("link", { name: "Next day" }).getAttribute("href")).toBe(
      "/briefing?day=2026-03-03",
    );
  });
});

describe("the card on Today", () => {
  it("shows the day not closed and one line for all locations", () => {
    render(<BriefingCard briefing={briefing} branchId={null} />);
    expect(screen.getByText("Day not closed: South")).toBeTruthy();
    expect(screen.getByText(/2 days, the first is 27 Feb 2026/)).toBeTruthy();
    expect(screen.getByText(/4 finished, 1 late, 0 cancelled. Today: 7 planned/)).toBeTruthy();
  });
  it("follows the location picked on Today", () => {
    render(<BriefingCard briefing={briefing} branchId="p1" />);
    expect(screen.queryByText(/Day not closed/)).toBeNull();
    expect(screen.getByText(/Today: 6 planned/)).toBeTruthy();
  });
  it("is not there when it has nothing to say", () => {
    const { container } = render(<BriefingCard briefing={briefing} branchId="other" />);
    expect(container.innerHTML).toBe("");
  });
});

describe("the switch and the time", () => {
  const open = (canEdit = true) => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: { isOn: true, at: "07:30" } });
    render(<BriefingSettings isOn at="08:00" canEdit={canEdit} save={save} />);
    return save;
  };
  const type = (v: string) =>
    fireEvent.change(screen.getByLabelText("Time"), { target: { value: v } });

  it("refuses a time that is not in the morning before it is sent", () => {
    open();
    type("2:00 PM");
    expect(screen.getByText("Choose a time between 4:00 AM and 11:59 AM.")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Save briefing" })).toHaveProperty("disabled", true);
  });
  it("saves both together", async () => {
    const save = open();
    type("7:30 am");
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save briefing" })));
    expect(save.mock.calls[0]?.[0]).toEqual({ isOn: true, at: "7:30 am" });
    expect(screen.getByLabelText("Time")).toHaveProperty("value", "7:30 AM");
  });
  it("only shows it to anyone but the Super Admin", () => {
    open(false);
    expect(screen.getByRole("switch")).toHaveProperty("disabled", true);
    expect(screen.queryByRole("button", { name: "Save briefing" })).toBeNull();
  });
});
