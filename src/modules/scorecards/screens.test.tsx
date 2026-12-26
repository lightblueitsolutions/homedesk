import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { ReactElement } from "react";

const push = vi.fn();
const refresh = vi.fn();
const answers: Record<string, unknown> = {};
const rpc = vi.fn(async (name: string, args?: unknown) => {
  void args;
  return { data: answers[name] ?? null, error: null };
});
let settings: { driver_delivery_weight_percent: number; is_public_leaderboard: boolean };
let me: { tenantId: string; isOwner: boolean; permissions: Record<string, string> };

vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh }),
  notFound: () => {
    throw new Error("NOT FOUND");
  },
}));
vi.mock("@/core/auth/access", () => ({ requireStaff: async () => me }));
vi.mock("@/core/regional/server", async () => {
  const { bindFormats, FALLBACK_REGIONAL } = await import("@/core/regional/bound");
  return { getFormats: async () => bindFormats(FALLBACK_REGIONAL) };
});
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => ({
    rpc,
    from: () => ({
      select: () => ({
        eq: () => ({ maybeSingle: async () => ({ data: settings, error: null }) }),
      }),
    }),
  }),
}));

const { LeaderboardPage, OrdersPage, ScorecardPage, TeamPage } = await import("./server/pages");
const { ScorecardSettingsScreen } = await import("./components/ScorecardSettingsScreen");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const time = { period: "month", from: "2026-12-01", to: "2026-12-31", today: "2026-12-26" };
const card = {
  branch_id: id(80),
  branch_name: "Central",
  staff_id: id(1),
  can_open_ratings: true,
  deliveries: 12,
  driver_ratings: 4,
  driver_average: null,
  score: null,
  score_place: null,
  score_of: 0,
  finished: 12,
  finished_place: 2,
  finished_of: 5,
  ratings: 4,
  average: null,
  overdue_days: 1,
  taken: 0,
  taken_place: null,
  taken_of: 0,
  sent: 0,
  sent_on_time: 0,
  leads: 0,
  leads_place: null,
  leads_of: 0,
  sales: 0,
};
const mine = {
  ...time,
  staff_id: id(1),
  name: "Demo Driver",
  is_me: true,
  delivery_weight: 50,
  overdue_since: "2026-12-05",
  cards: [card],
};
const show = async (page: Promise<ReactElement> | ReactElement) => render(await page);
const query = (q: Record<string, string> = {}) => Promise.resolve(q);

beforeEach(() => {
  for (const k of Object.keys(answers)) delete answers[k];
  rpc.mockClear();
  push.mockClear();
  settings = { driver_delivery_weight_percent: 50, is_public_leaderboard: false };
  me = { tenantId: id(9), isOwner: false, permissions: {} };
});

describe("my scorecard", () => {
  it("a driver with four ratings reads not enough ratings, and no score", async () => {
    answers.scorecard = mine;
    await show(ScorecardPage({ base: "/scorecards", query: query() }));
    expect(screen.getByRole("heading", { name: "My scorecard" })).toBeTruthy();
    expect(screen.getByText("December 2026")).toBeTruthy();
    expect(screen.getAllByText("Not enough ratings")).toHaveLength(3);
    expect(screen.getAllByText("4 ratings. An average needs 5.")).toHaveLength(2);
    // One's own place shows, also while the leaderboard is off.
    expect(screen.getByText("Place 2 of 5")).toBeTruthy();
    expect(screen.getByText(/Counted from 5 Dec 2026/)).toBeTruthy();
  });

  it("opens the orders behind a number, for the same time and place", async () => {
    answers.scorecard = { ...mine, period: "week", from: "2026-12-21", to: "2026-12-27" };
    await show(
      ScorecardPage({
        base: "/field/scorecard",
        query: query({ period: "week", on: "2026-12-22" }),
      }),
    );
    expect(
      screen
        .getByRole("link", { name: "See the orders behind Orders delivered" })
        .getAttribute("href"),
    ).toBe(`/field/scorecard/orders?period=week&on=2026-12-22&loc=${id(80)}&what=delivery`);
    expect(screen.getByRole("link", { name: "Week before" }).getAttribute("href")).toBe(
      "/field/scorecard?period=week&on=2026-12-14",
    );
    expect(screen.queryByRole("link", { name: "Week after" })).toBeNull();
  });

  it("has a tab only for the pages the person may open", async () => {
    answers.scorecard = mine;
    const first = await show(ScorecardPage({ base: "/scorecards", query: query() }));
    expect(screen.queryByRole("link", { name: "Everybody" })).toBeNull();
    expect(screen.queryByRole("link", { name: "Leaderboard" })).toBeNull();
    first.unmount();
    me.permissions = { "insights.view_reports": "all" };
    settings.is_public_leaderboard = true;
    await show(ScorecardPage({ base: "/scorecards", query: query() }));
    expect(screen.getByRole("link", { name: "Everybody" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Leaderboard" })).toBeTruthy();
  });

  it("is not there when the database gives nothing", async () => {
    await expect(
      ScorecardPage({ base: "/scorecards", query: query({ who: id(2) }) }),
    ).rejects.toThrow("NOT FOUND");
  });

  it("says why ratings of somebody else are missing", async () => {
    const hidden: Partial<typeof card> = { ...card };
    for (const k of [
      "driver_ratings",
      "driver_average",
      "score",
      "ratings",
      "average",
      "sales",
      "overdue_days",
    ] as const)
      delete hidden[k];
    answers.scorecard = { ...mine, is_me: false, cards: [hidden] };
    await show(ScorecardPage({ base: "/scorecards", query: query({ who: id(1) }) }));
    expect(screen.getByRole("heading", { name: "Scorecard of Demo Driver" })).toBeTruthy();
    expect(screen.getByText(/You do not see ratings at Central/)).toBeTruthy();
    expect(screen.queryByText("Not enough ratings")).toBeNull();
  });
});

describe("everybody at a location", () => {
  const team = {
    ...time,
    branch_id: id(80),
    sees_ratings: true,
    sees_money: false,
    branches: [
      { id: id(80), name: "Central" },
      { id: id(81), name: "Harbour" },
    ],
    rows: [{ ...card, name: "Demo Driver" }],
  };
  it("lists people with a link to their card, and only the numbers the reader may see", async () => {
    answers.scorecard_team = team;
    await show(TeamPage({ base: "/scorecards", query: query() }));
    expect(screen.getByRole("link", { name: "Demo Driver" }).getAttribute("href")).toBe(
      `/scorecards?who=${id(1)}`,
    );
    const heads = screen.getAllByRole("term").map((h) => h.textContent);
    expect(heads).toContain("Driver score");
    expect(heads).not.toContain("Sales credited");
    expect(heads).not.toContain("Days cash was overdue");
    fireEvent.change(screen.getByRole("combobox"), { target: { value: id(81) } });
    expect(push).toHaveBeenCalledWith(`/scorecards/team?loc=${id(81)}`, { scroll: false });
  });
  it("is not there for people without the right", async () => {
    await expect(TeamPage({ base: "/scorecards", query: query() })).rejects.toThrow("NOT FOUND");
  });
});

describe("the orders behind a number", () => {
  it("says how many were counted and how many are not shown", async () => {
    answers.scorecard = mine;
    answers.scorecard_orders = {
      total: 3,
      shown: 2,
      hidden: 1,
      rows: [
        { id: id(5), number: "AB-000005", at: "2026-12-20T05:30:00Z", late: true, workspace: "W" },
        { id: id(6), number: "AB-000006", at: "2026-12-19T05:30:00Z", late: false, workspace: "W" },
      ],
    };
    await show(
      OrdersPage({
        base: "/scorecards",
        jobPath: "/jobs",
        query: query({ what: "sent", loc: id(80) }),
      }),
    );
    expect(screen.getByText(/3 orders counted\. 1 of them is not shown/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "AB-000005" }).getAttribute("href")).toBe(
      `/jobs/${id(5)}`,
    );
    expect(screen.getByText("Late")).toBeTruthy();
    expect(screen.getByText("On time")).toBeTruthy();
  });
  it("needs a number and a place, and answers nothing when the database refuses", async () => {
    answers.scorecard = mine;
    await expect(
      OrdersPage({ base: "/scorecards", jobPath: "/jobs", query: query({ what: "sent" }) }),
    ).rejects.toThrow("NOT FOUND");
    await expect(
      OrdersPage({
        base: "/scorecards",
        jobPath: "/jobs",
        query: query({ what: "sale", loc: id(80) }),
      }),
    ).rejects.toThrow("NOT FOUND");
  });
});

describe("when the numbers cannot be read", () => {
  it.each([
    ["scorecard", ScorecardPage],
    ["scorecard_team", TeamPage],
    ["leaderboard", LeaderboardPage],
  ] as const)("says so for %s, not that there is no such page", async (_name, Page) => {
    rpc.mockResolvedValueOnce({ data: null, error: { message: "timeout" } } as never);
    await show(Page({ base: "/scorecards", query: query() }));
    expect(screen.getByRole("alert").textContent).toBe(
      "This could not be loaded. Refresh to try again.",
    );
  });
  it("says so for the orders behind a number", async () => {
    answers.scorecard = mine;
    rpc.mockResolvedValueOnce({ data: null, error: { message: "timeout" } } as never);
    await show(
      OrdersPage({
        base: "/scorecards",
        jobPath: "/orders",
        query: query({ what: "delivery", loc: id(80) }),
      }),
    );
    expect(screen.getByRole("alert")).toBeTruthy();
  });
});

describe("the leaderboard", () => {
  it("answers nothing by its direct address while it is off", async () => {
    await expect(LeaderboardPage({ base: "/scorecards", query: query() })).rejects.toThrow(
      "NOT FOUND",
    );
  });
  it("shows names, places and numbers, and marks the reader", async () => {
    settings.is_public_leaderboard = true;
    answers.leaderboard = {
      ...time,
      branch_id: id(80),
      branches: [{ id: id(80), name: "Central" }],
      boards: {
        finished: [
          { place: 1, name: "First Person", value: 9, is_me: false },
          { place: 2, name: "Demo Driver", value: 7, is_me: true },
        ],
        score: [{ place: 1, name: "First Person", value: 91, is_me: false }],
      },
    };
    await show(LeaderboardPage({ base: "/scorecards", query: query() }));
    const board = within(screen.getByRole("region", { name: "Orders finished" }));
    const rows = board.getAllByRole("listitem");
    expect(rows.map((r) => r.textContent)).toEqual(["1First Person9", "2Demo DriverYou7"]);
    // The driver score comes only to people who may see ratings, and then with its number.
    const score = within(screen.getByRole("region", { name: "Driver score" }));
    expect(score.getByRole("listitem").textContent).toBe("1First Person91");
    expect(screen.queryByRole("region", { name: "Orders taken" })).toBeNull();
    // One location: nothing to choose.
    expect(screen.queryByRole("combobox")).toBeNull();
  });
});

describe("the settings of the scorecards", () => {
  it("the two weights always add up to 100, and the switch is saved with them", async () => {
    const save = vi.fn(async () => ({ ok: true as const }));
    render(
      <ScorecardSettingsScreen initial={{ deliveryWeight: 50, leaderboard: false }} save={save} />,
    );
    expect(screen.getByText("The rating counts 50%.")).toBeTruthy();
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "70" } });
    expect(screen.getByText("The rating counts 30%.")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch"));
    fireEvent.click(screen.getByRole("button", { name: "Save scorecards" }));
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith(
        { deliveryWeight: 70, leaderboard: true },
        expect.any(String),
      ),
    );
  });
  it("refuses 101 before anything is sent", () => {
    const save = vi.fn();
    render(
      <ScorecardSettingsScreen initial={{ deliveryWeight: 50, leaderboard: false }} save={save} />,
    );
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "101" } });
    fireEvent.click(screen.getByRole("button", { name: "Save scorecards" }));
    expect(screen.getByRole("alert").textContent).toContain("0 to 100");
    expect(save).not.toHaveBeenCalled();
  });
});
